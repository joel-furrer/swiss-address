mod cascade;
mod db;

use axum::extract::rejection::QueryRejection;
use axum::{
    Json, Router,
    extract::{Query, State},
    http::{HeaderValue, StatusCode, header},
    response::{Html, IntoResponse, Response},
    routing::get,
};
use hyper_util::{rt::TokioIo, service::TowerToHyperService};
use odbc_api::{Connection, ConnectionOptions, environment};
use serde::Deserialize;
use serde_json::{Value, json};
use std::time::Duration;
use std::{env, net::SocketAddr, sync::Arc};
use thiserror::Error;
use tokio::sync::Semaphore;

#[derive(Debug, Error)]
enum ApiError {
    #[error("{0}")]
    Input(&'static str),
    #[error("This edition is unavailable.")]
    Edition,
    #[error("No published directory is available.")]
    Unavailable,
    #[error("The directory is busy. Please retry.")]
    Busy,
    #[error("The directory database could not complete the request.")]
    Db(#[from] odbc_api::Error),
    #[error("Unexpected directory result.")]
    Result,
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let status = match &self {
            Self::Input(_) => StatusCode::BAD_REQUEST,
            Self::Edition => StatusCode::NOT_FOUND,
            Self::Unavailable | Self::Busy | Self::Db(_) => StatusCode::SERVICE_UNAVAILABLE,
            Self::Result => StatusCode::INTERNAL_SERVER_ERROR,
        };
        if let Self::Db(odbc_api::Error::Diagnostics { record, function }) = &self {
            eprintln!(
                "{function} SQLSTATE {} native {}",
                record.state.as_str(),
                record.native_error
            );
        }
        (status, Json(json!({"error": self.to_string()}))).into_response()
    }
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
struct Filters {
    postcode: String,
    locality: String,
    street: String,
    house: String,
    kind: String,
    prefix: String,
    version: Option<String>,
    locality_id: Option<cascade::LocalityId>,
    street_id: Option<cascade::StreetId>,
    house_id: Option<cascade::HouseId>,
    unnumbered: bool,
}

#[derive(Clone, Copy, PartialEq)]
enum Operation {
    Ready,
    Edition,
    Suggest,
    Localities,
    Streets,
    Houses,
    Selection,
    Search,
    Validate,
}

impl Filters {
    fn validate(&mut self, operation: Operation) -> Result<(), ApiError> {
        for (value, limit) in [
            (&mut self.locality, 80),
            (&mut self.street, 100),
            (&mut self.house, 24),
            (&mut self.prefix, 100),
        ] {
            if value.chars().any(char::is_control) || value.chars().count() > limit {
                return Err(ApiError::Input(
                    "Text exceeds its field limit or contains a control character.",
                ));
            }
            *value = value.trim().to_owned();
        }
        if !self.postcode.is_empty()
            && (self.postcode.len() != 4
                || self.postcode.starts_with('0')
                || !self.postcode.bytes().all(|b| b.is_ascii_digit()))
        {
            return Err(ApiError::Input("Enter a four-digit postal code."));
        }
        if self
            .version
            .as_ref()
            .is_some_and(|v| v.len() != 64 || !v.bytes().all(|b| b.is_ascii_hexdigit()))
        {
            return Err(ApiError::Input("Use the edition's SHA-256 identifier."));
        }
        if let Some(v) = self.version.as_mut() {
            v.make_ascii_lowercase();
        }
        if self.unnumbered && (operation != Operation::Houses || !self.prefix.is_empty()) {
            return Err(ApiError::Input(
                "Unnumbered lookup requires a selected street and an empty prefix.",
            ));
        }
        let has_ids =
            self.locality_id.is_some() || self.street_id.is_some() || self.house_id.is_some();
        let legacy_fields = !self.postcode.is_empty()
            || !self.locality.is_empty()
            || !self.street.is_empty()
            || !self.house.is_empty()
            || !self.kind.is_empty();
        if operation == Operation::Localities && legacy_fields {
            return Err(ApiError::Input("Enter a postal code or locality prefix."));
        }
        if has_ids
            || matches!(
                operation,
                Operation::Streets | Operation::Houses | Operation::Selection
            )
        {
            if self.version.is_none() || self.locality_id.is_none() {
                return Err(ApiError::Input(
                    "Select a postal locality and supply its edition.",
                ));
            }
            if legacy_fields {
                return Err(ApiError::Input("Use identifiers for a selected address."));
            }
            let valid = match operation {
                Operation::Search => self.house_id.is_none() && self.prefix.is_empty(),
                Operation::Streets => self.street_id.is_none() && self.house_id.is_none(),
                Operation::Houses => self.street_id.is_some() && self.house_id.is_none(),
                Operation::Selection => {
                    self.street_id.is_some() && self.house_id.is_some() && self.prefix.is_empty()
                }
                _ => false,
            };
            return if valid {
                Ok(())
            } else {
                Err(ApiError::Input("Invalid address selection."))
            };
        }
        if operation == Operation::Localities
            && (self.prefix.is_empty()
                || (self.prefix.bytes().all(|c| c.is_ascii_digit()) && self.prefix.len() > 4))
        {
            return Err(ApiError::Input(
                "Enter a locality name or up to four postcode digits.",
            ));
        }
        match operation {
            Operation::Suggest
                if !matches!(self.kind.as_str(), "locality" | "street")
                    || self.prefix.is_empty() =>
            {
                Err(ApiError::Input(
                    "Choose locality or street and enter a prefix.",
                ))
            }
            Operation::Suggest if self.kind == "street" && self.postcode.is_empty() => Err(
                ApiError::Input("Enter a postal code for street suggestions."),
            ),
            Operation::Search if self.postcode.is_empty() && self.locality.is_empty() => {
                Err(ApiError::Input("Enter a postal code or locality."))
            }
            Operation::Validate
                if self.locality.is_empty()
                    || self.postcode.is_empty()
                    || self.street.is_empty() =>
            {
                Err(ApiError::Input(
                    "Validation needs a postal code, locality and street.",
                ))
            }
            _ => Ok(()),
        }
    }
}

struct Directory {
    idle: std::sync::Mutex<Vec<Connection<'static>>>,
    dsn: String,
    capacity: Arc<Semaphore>,
}

impl Directory {
    fn connect(&self) -> Result<Connection<'static>, ApiError> {
        if let Some(conn) = self.idle.lock().map_err(|_| ApiError::Result)?.pop() {
            return Ok(conn);
        }
        let conn = environment()?.connect(
            &self.dsn,
            "",
            "",
            ConnectionOptions {
                login_timeout_sec: Some(5),
                ..Default::default()
            },
        )?;
        db::verify_server(&conn, &self.dsn)?;
        Ok(conn)
    }
}

async fn perform(
    app: Arc<Directory>,
    mut f: Filters,
    op: Operation,
) -> Result<Json<Value>, ApiError> {
    f.validate(op)?;
    let permit = app
        .capacity
        .clone()
        .try_acquire_owned()
        .map_err(|_| ApiError::Busy)?;
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let conn = app.connect()?;
        let data: Result<Value, ApiError> = match op {
            Operation::Ready => match db::edition(&conn, None) {
                Ok(_) => Ok(json!({"database":app.dsn,"ready":true,"published":true})),
                Err(ApiError::Unavailable) => {
                    Ok(json!({"database":app.dsn,"ready":true,"published":false}))
                }
                Err(error) => Err(error),
            },
            Operation::Edition => db::edition(&conn, f.version.as_deref()).map(|v| json!(v)),
            Operation::Suggest => db::suggest(&conn, &f).map(|v| json!(v)),
            Operation::Localities => cascade::localities(&conn, &f),
            Operation::Streets => cascade::streets(&conn, &f),
            Operation::Houses => cascade::houses(&conn, &f),
            Operation::Selection => cascade::addresses(&conn, &f).map(|v| json!(v)),
            Operation::Search if f.locality_id.is_some() => {
                cascade::addresses(&conn, &f).map(|v| json!(v))
            }
            Operation::Search | Operation::Validate => {
                db::lookup(&conn, &f, op == Operation::Validate).map(|v| json!(v))
            }
        };
        // Only a verified, healthy connection can return to another request.
        if !matches!(data, Err(ApiError::Db(_) | ApiError::Result)) {
            app.idle.lock().map_err(|_| ApiError::Result)?.push(conn);
        }
        data.map(Json)
    })
    .await
    .map_err(|_| ApiError::Result)?
}

fn router(app: Arc<Directory>) -> Router {
    let mut routes = Router::new()
        .route(
            "/",
            get(|| async { Html(include_str!("../web/index.html")) }),
        )
        .route(
            "/directory.css",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "text/css; charset=utf-8")],
                    include_str!("../web/directory.css"),
                )
            }),
        )
        .route(
            "/directory.js",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "text/javascript; charset=utf-8")],
                    include_str!("../web/directory.js"),
                )
            }),
        );
    for (path, op) in [
        ("/api/v1/ready", Operation::Ready),
        ("/api/v1/edition", Operation::Edition),
        ("/api/v1/search", Operation::Search),
        ("/api/v1/localities", Operation::Localities),
        ("/api/v1/streets", Operation::Streets),
        ("/api/v1/houses", Operation::Houses),
        ("/api/v1/selection", Operation::Selection),
        ("/api/v1/validate", Operation::Validate),
        ("/api/v1/autocomplete", Operation::Suggest),
    ] {
        routes = routes.route(
            path,
            get(
                move |State(app): State<Arc<Directory>>,
                      params: Result<Query<Filters>, QueryRejection>| {
                    async move {
                        let Query(f) =
                            params.map_err(|_| ApiError::Input("Invalid query parameters."))?;
                        perform(app, f, op).await
                    }
                },
            ),
        );
    }
    routes.layer(axum::middleware::map_response(|mut r:Response|async{
        r.headers_mut().insert(header::CONTENT_SECURITY_POLICY,HeaderValue::from_static("default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"));
        r.headers_mut().insert(header::X_CONTENT_TYPE_OPTIONS,HeaderValue::from_static("nosniff"));
        r.headers_mut().insert(header::CACHE_CONTROL,HeaderValue::from_static("no-store"));
        r
    })).with_state(app)
}

#[tokio::main(worker_threads = 2)]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let dsn = env::var("SWISS_ADDRESS_DATABASE").unwrap_or_else(|_| "CHADDR".into());
    if !matches!(dsn.as_str(), "CHADDR" | "CHADDRT") {
        return Err("expected CHADDR or CHADDRT".into());
    }
    let address: SocketAddr = env::var("SWISS_ADDRESS_LISTEN")
        .unwrap_or_else(|_| "127.0.0.1:8786".into())
        .parse()?;
    environment()?;
    let app = Arc::new(Directory {
        idle: std::sync::Mutex::new(Vec::new()),
        dsn,
        capacity: Arc::new(Semaphore::new(8)),
    });
    let listener = tokio::net::TcpListener::bind(address).await?;
    eprintln!("SwissAddress listening on {}", listener.local_addr()?);
    let routes = router(app);
    let sockets = Arc::new(Semaphore::new(32));
    let mut terminate = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    loop {
        let incoming = async {
            let permit = sockets.clone().acquire_owned().await?;
            let (stream, _) = listener.accept().await?;
            Ok::<_, Box<dyn std::error::Error>>((permit, stream))
        };
        let (permit, stream) = tokio::select! {
            _ = terminate.recv() => break,
            result = incoming => result?,
        };
        let handler = TowerToHyperService::new(routes.clone());
        tokio::spawn(async move {
            let _permit = permit;
            let mut http = hyper::server::conn::http1::Builder::new();
            http.keep_alive(false)
                .max_buf_size(16 * 1024)
                .max_headers(64);
            let connection = http.serve_connection(TokioIo::new(stream), handler);
            // Bound partial requests and client writes even after a read-only query finishes.
            let _ = tokio::time::timeout(Duration::from_secs(30), connection).await;
        });
    }
    // Let accepted requests finish before systemd retires this release.
    let _drained = tokio::time::timeout(Duration::from_secs(31), sockets.acquire_many(32)).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn endpoints_require_sufficient_input() {
        let mut f = Filters::default();
        assert!(f.validate(Operation::Validate).is_err());
        assert!(f.validate(Operation::Search).is_err());
        f.kind = "street".into();
        f.prefix = "Rue".into();
        assert!(f.validate(Operation::Suggest).is_err());
        f.postcode = "1000".into();
        assert!(f.validate(Operation::Suggest).is_ok());
        f.postcode = "１000".into();
        assert!(f.validate(Operation::Search).is_err());
    }
    #[test]
    fn scoped_routes_require_the_entire_pinned_parent_selection() {
        let mut f = Filters {
            version: Some("a".repeat(64)),
            locality_id: cascade::LocalityId::try_from("11".to_owned()).ok(),
            ..Filters::default()
        };
        assert!(f.validate(Operation::Streets).is_ok());
        assert!(f.validate(Operation::Houses).is_err());
        f.street_id = cascade::StreetId::try_from("31".to_owned()).ok();
        assert!(f.validate(Operation::Search).is_ok());
        assert!(f.validate(Operation::Houses).is_ok());
        assert!(f.validate(Operation::Selection).is_err());
        f.house_id = cascade::HouseId::try_from("51".to_owned()).ok();
        assert!(f.validate(Operation::Selection).is_ok());
        assert!(f.validate(Operation::Search).is_err());
        f.version = None;
        assert!(f.validate(Operation::Selection).is_err());
    }

    #[test]
    fn enforces_text_and_version_limits() {
        let mut f = Filters {
            postcode: "3000".into(),
            street: "A".repeat(101),
            ..Filters::default()
        };
        assert!(f.validate(Operation::Search).is_err());
        f.street = " Rue de l’École ".into();
        f.version = Some("x".repeat(64));
        assert!(f.validate(Operation::Search).is_err());
        f.version = Some("A".repeat(64));
        assert!(f.validate(Operation::Search).is_ok());
        assert_eq!(f.street, "Rue de l’École");
        assert_eq!(f.version, Some("a".repeat(64)));
    }
}
