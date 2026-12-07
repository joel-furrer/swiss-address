mod cascade;
mod config;
mod db;

use axum::extract::rejection::QueryRejection;
#[cfg(feature = "demo")]
use axum::response::Html;
use axum::{
    Json, Router,
    extract::{Query, State},
    http::{HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use hyper_util::{rt::TokioIo, service::TowerToHyperService};
use odbc_api::{Connection, ConnectionOptions, environment};
use serde::Deserialize;
use serde_json::{Value, json};
use std::sync::Arc;
use std::time::Duration;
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
    config: config::Config,
    capacity: Arc<Semaphore>,
}

impl Directory {
    fn connect(&self) -> Result<Connection<'static>, ApiError> {
        if let Some(conn) = self.idle.lock().map_err(|_| ApiError::Result)?.pop() {
            return Ok(conn);
        }
        let conn = environment()?.connect(
            &self.config.dsn,
            if self.config.password.is_some() {
                &self.config.reader
            } else {
                ""
            },
            self.config.password.as_deref().unwrap_or(""),
            ConnectionOptions {
                login_timeout_sec: Some(5),
                ..Default::default()
            },
        )?;
        db::verify_server(&conn, &self.config.database, &self.config.reader)?;
        conn.set_autocommit(false)?;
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
        let edition = db::edition(&conn, f.version.as_deref(), app.config.historical_reads);
        let data: Result<Value, ApiError> = (|| match op {
            Operation::Ready => match edition {
                Ok(_) => Ok(json!({"database":app.config.database,"ready":true,"published":true})),
                Err(ApiError::Unavailable) => {
                    Ok(json!({"database":app.config.database,"ready":true,"published":false}))
                }
                Err(error) => Err(error),
            },
            Operation::Edition => edition.map(|v| json!(v)),
            Operation::Suggest => db::suggest(&conn, &f, edition?).map(|v| json!(v)),
            Operation::Localities => cascade::localities(&conn, &f, edition?),
            Operation::Streets => cascade::streets(&conn, &f, edition?),
            Operation::Houses => cascade::houses(&conn, &f, edition?),
            Operation::Selection => cascade::addresses(&conn, &f, edition?).map(|v| json!(v)),
            Operation::Search if f.locality_id.is_some() => {
                cascade::addresses(&conn, &f, edition?).map(|v| json!(v))
            }
            Operation::Search | Operation::Validate => {
                db::lookup(&conn, &f, op == Operation::Validate, edition?).map(|v| json!(v))
            }
        })();
        if data.is_ok() {
            conn.commit()?;
        } else {
            conn.rollback()?;
        }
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
    let mut routes =
        Router::new().route("/api/v1/live", get(|| async { Json(json!({"live":true})) }));
    #[cfg(feature = "demo")]
    if app.config.demo {
        routes = routes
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
    }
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
    let config = config::from_process().map_err(|error| error.to_string())?;
    if config.demo && !cfg!(feature = "demo") {
        return Err("This build excludes demo assets. Install the swiss-address package to enable the demo.".into());
    }
    if config.check {
        println!("Configuration valid");
        return Ok(());
    }
    let workers = config.workers;
    let connections = config.connections;
    let request_seconds = config.request_seconds;
    environment()?;
    let address = config.listen;
    let app = Arc::new(Directory {
        idle: std::sync::Mutex::new(Vec::new()),
        config,
        capacity: Arc::new(Semaphore::new(workers)),
    });
    if app.config.doctor {
        match app.connect().and_then(|conn| {
            let result = db::edition(&conn, None, false);
            conn.rollback()?;
            result
        }) {
            Ok(_) => println!("Verified reader identity, schema and active edition"),
            Err(ApiError::Unavailable) => {
                println!("Verified reader identity and schema. Import the first edition.")
            }
            Err(ApiError::Db(odbc_api::Error::Diagnostics { record, .. })) => {
                return Err(format!("Db2 SQLSTATE {}. Check ODBCINI, the 64-bit IBM driver (libdb2o.so), TLS settings and reader credentials.", record.state.as_str()).into());
            }
            Err(error) => return Err(error.to_string().into()),
        }
        return Ok(());
    }
    let listener = tokio::net::TcpListener::bind(address).await?;
    eprintln!("SwissAddress listening on {}", listener.local_addr()?);
    let routes = router(app);
    let sockets = Arc::new(Semaphore::new(connections as usize));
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
            let _ = tokio::time::timeout(Duration::from_secs(request_seconds), connection).await;
        });
    }
    // Let accepted requests finish before systemd retires this release.
    let _drained = tokio::time::timeout(
        Duration::from_secs(request_seconds + 1),
        sockets.acquire_many(connections),
    )
    .await?;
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
