mod worker;
pub use swiss_address_config as config;
use swiss_address_db2::reader::ReadError;
use swiss_address_protocol::{Filters, InputError, Operation};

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
use serde_json::{Value, json};
use std::sync::Arc;
use std::time::Duration;
use thiserror::Error;
use tokio::sync::Semaphore;

#[derive(Debug, Error)]
enum ApiError {
    #[error(transparent)]
    Input(#[from] InputError),
    #[error(transparent)]
    Read(#[from] ReadError),
    #[error("The directory is busy. Please retry.")]
    Busy,
    #[error("{1}")]
    Worker(StatusCode, String),
}

impl ApiError {
    fn status(&self) -> StatusCode {
        let status = match self {
            Self::Worker(status, _) => *status,
            Self::Input(_) => StatusCode::BAD_REQUEST,
            Self::Read(ReadError::Edition) => StatusCode::NOT_FOUND,
            Self::Read(ReadError::Result) => StatusCode::INTERNAL_SERVER_ERROR,
            Self::Read(_) | Self::Busy => StatusCode::SERVICE_UNAVAILABLE,
        };
        if let Self::Read(error) = self
            && let Some(state) = error.sqlstate()
        {
            tracing::warn!(sqlstate = state, "Db2 request failed");
        }
        status
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status(), Json(json!({"error": self.to_string()}))).into_response()
    }
}

struct Directory {
    reader: worker::Pool,
    #[cfg(feature = "demo")]
    demo: bool,
    capacity: Arc<Semaphore>,
}

async fn perform(
    app: Arc<Directory>,
    mut f: Filters,
    op: Operation,
) -> Result<Json<Value>, ApiError> {
    f.validate(op)?;
    let _permit = app
        .capacity
        .clone()
        .try_acquire_owned()
        .map_err(|_| ApiError::Busy)?;
    app.reader.query(&f, op).await.map(Json)
}

fn router(app: Arc<Directory>) -> Router {
    let mut routes =
        Router::new().route("/api/v1/live", get(|| async { Json(json!({"live":true})) }));
    #[cfg(feature = "demo")]
    if app.demo {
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
                            params.map_err(|_| InputError("Invalid query parameters."))?;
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

pub fn serve(config: config::Config) -> Result<(), Box<dyn std::error::Error>> {
    match config.backend {
        config::Backend::Sqlite(_) if !cfg!(feature = "sqlite") => {
            return Err("This package excludes SQLite.".into());
        }
        config::Backend::Postgres { .. } if !cfg!(feature = "postgres") => {
            return Err("This package excludes PostgreSQL.".into());
        }
        _ => (),
    }
    if std::env::var_os(worker::CHILD).is_some() {
        return worker::run(config);
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()?;
    let result = runtime.block_on(run(config));
    runtime.shutdown_timeout(Duration::from_secs(2));
    result
}

async fn run(config: config::Config) -> Result<(), Box<dyn std::error::Error>> {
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
    let address = config.listen;
    let doctor = config.doctor;
    let app = Arc::new(Directory {
        #[cfg(feature = "demo")]
        demo: config.demo,
        reader: worker::Pool::new(config.login_seconds),
        capacity: Arc::new(Semaphore::new(workers)),
    });
    if doctor {
        use tokio::signal::unix::{SignalKind, signal};

        let mut interrupt = signal(SignalKind::interrupt())?;
        let mut terminate = signal(SignalKind::terminate())?;
        let cancelled = async {
            tokio::select! {
                _ = interrupt.recv() => (),
                _ = terminate.recv() => (),
            }
        };
        let message = app
            .reader
            .diagnose(Duration::from_secs(request_seconds), cancelled)
            .await?;
        println!("{}", message.as_str().ok_or(ReadError::Result)?);
        return Ok(());
    }
    let listener = tokio::net::TcpListener::bind(address).await?;
    tracing::info!("SwissAddress listening on {}", listener.local_addr()?);
    let routes = router(app.clone());
    let sockets = Arc::new(Semaphore::new(connections as usize));
    let mut exits = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::child())?;
    let mut terminate = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    loop {
        let incoming = async {
            let permit = sockets.clone().acquire_owned().await?;
            let (stream, _) = listener.accept().await?;
            Ok::<_, Box<dyn std::error::Error>>((permit, stream))
        };
        let (permit, stream) = tokio::select! {
            _ = terminate.recv() => break,
            _ = exits.recv() => {
                app.reader.reap()?;
                continue;
            }
            result = tokio::signal::ctrl_c() => {result?; break;}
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
    app.reader.close().await?;
    Ok(())
}
