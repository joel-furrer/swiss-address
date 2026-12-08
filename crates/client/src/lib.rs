//! A bounded, read-only HTTP client for the versioned public API.
use serde_json::Value;
use std::time::Duration;
use thiserror::Error;
use url::Url;

#[derive(Debug, Error)]
pub enum ClientError {
    #[error("expected an HTTP(S) API base URL without credentials, query or fragment")]
    BaseUrl,
    #[error("API returned HTTP {0}")]
    Status(u16),
    #[error("API request failed")]
    Transport(#[source] Box<ureq::Error>),
    #[error("expected an application/json response")]
    ContentType,
    #[error("invalid JSON response")]
    Response(#[from] serde_json::Error),
}

pub use swiss_address_protocol::{
    Operation as Endpoint,
    response::{Edition, Matches, Outcome},
};

pub struct Client {
    base: Url,
    http: ureq::Agent,
}

impl Client {
    pub fn new(base: &str) -> Result<Self, ClientError> {
        let mut base = Url::parse(base).map_err(|_| ClientError::BaseUrl)?;
        if !matches!(base.scheme(), "http" | "https")
            || base.host().is_none()
            || !base.username().is_empty()
            || base.password().is_some()
            || base.fragment().is_some()
            || base.query().is_some()
        {
            return Err(ClientError::BaseUrl);
        }
        base.path_segments_mut()
            .map_err(|_| ClientError::BaseUrl)?
            .pop_if_empty();
        let config = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(35)))
            .max_redirects(0)
            .build();
        Ok(Self {
            base,
            http: config.into(),
        })
    }

    pub fn edition(&self) -> Result<Edition, ClientError> {
        self.request(Endpoint::Edition, &[])
    }

    pub fn validate(
        &self,
        postcode: &str,
        locality: &str,
        street: &str,
        house: &str,
    ) -> Result<Matches, ClientError> {
        self.request(
            Endpoint::Validate,
            &[
                ("postcode", postcode),
                ("locality", locality),
                ("street", street),
                ("house", house),
            ],
        )
    }

    pub fn search(&self, fields: &[(&str, &str)]) -> Result<Matches, ClientError> {
        self.request(Endpoint::Search, fields)
    }

    pub fn get(&self, endpoint: Endpoint, query: &[(&str, &str)]) -> Result<Value, ClientError> {
        self.request(endpoint, query)
    }

    fn request<T: serde::de::DeserializeOwned>(
        &self,
        endpoint: Endpoint,
        query: &[(&str, &str)],
    ) -> Result<T, ClientError> {
        let mut url = self.base.clone();
        url.path_segments_mut()
            .map_err(|_| ClientError::BaseUrl)?
            .push(endpoint.path());
        if !query.is_empty() {
            url.query_pairs_mut().extend_pairs(query);
        }
        let mut response = self.http.get(url.as_str()).call().map_err(|e| match e {
            ureq::Error::StatusCode(code) => ClientError::Status(code),
            e => ClientError::Transport(Box::new(e)),
        })?;
        if !response.status().is_success() {
            return Err(ClientError::Status(response.status().as_u16()));
        }
        if response.body().mime_type() != Some("application/json") {
            return Err(ClientError::ContentType);
        }
        let bytes = response
            .body_mut()
            .with_config()
            .limit(262144)
            .read_to_vec()
            .map_err(|e| ClientError::Transport(Box::new(e)))?;
        Ok(serde_json::from_slice(&bytes)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_credentials_and_ambiguous_base_urls() {
        for base in [
            "ftp://localhost",
            "relative",
            "https://a:b@localhost",
            "https://localhost?q",
            "https://localhost#f",
        ] {
            assert!(matches!(Client::new(base), Err(ClientError::BaseUrl)));
        }
    }
}
