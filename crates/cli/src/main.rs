use clap::{Parser, Subcommand};
use std::error::Error;
use std::fs::File;
use std::io::{self, BufReader, Write};
use std::path::PathBuf;
use std::process::ExitCode;
use swiss_address::{archive, inspect, stage};
use swiss_address_client::{Client, Endpoint};
use swiss_address_service::config;

#[derive(Parser)]
#[command(version, about = "Import and query the Swiss Post sorting directory")]
struct Cli {
    /// Application diagnostic verbosity on stderr.
    #[arg(long, global = true, env = "SWISS_ADDRESS_LOG", default_value = "info")]
    log_level: tracing_subscriber::filter::LevelFilter,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Apply or verify immutable application migrations as the schema owner.
    Migrate {
        #[arg(required_unless_present = "config", conflicts_with = "config")]
        database: Option<String>,
        #[arg(long)]
        config: Option<PathBuf>,
    },
    /// Publish a complete local archive or reconcile an interrupted run.
    Import {
        #[arg(required_unless_present = "config")]
        database: Option<String>,
        #[arg(long, required_unless_present = "recover", conflicts_with = "recover")]
        archive: Option<PathBuf>,
        /// Require this digest on the validated archive before opening a writer session.
        #[arg(long, requires = "archive")]
        expected_sha256: Option<String>,
        #[arg(long, env = "SWISS_ADDRESS_CONFIG")]
        config: Option<PathBuf>,
        /// Logged Db2 IMPORT commit group size.
        #[arg(long, env = "SWISS_ADDRESS_BATCH_SIZE", requires = "archive")]
        batch_size: Option<std::num::NonZeroU16>,
        #[arg(long, env = "SWISS_ADDRESS_WORK_PARENT")]
        work_parent: Option<PathBuf>,
        #[arg(long, conflicts_with = "archive")]
        recover: Option<PathBuf>,
    },
    /// Refresh optimizer statistics as the project table owner.
    RefreshStats { database: String },
    #[command(hide = true)]
    VerifyPublish { database: String },
    /// Inspect and manage validated retained editions.
    Dataset {
        #[command(subcommand)]
        action: Dataset,
    },
    /// Start the read-only HTTP service.
    Serve(Server),
    /// Check the reader identity, schema and publication.
    Doctor(Server),
    /// Validate service settings and credential access.
    ConfigCheck(Server),
    /// Inspect and validate configuration.
    Config {
        #[command(subcommand)]
        action: Configuration,
    },
    /// Inspect an uncompressed member file or stdin (-).
    Inspect { input: PathBuf },
    /// Verify a local sorting-directory ZIP.
    InspectArchive { input: PathBuf },
    /// Write verified Db2 DEL files into a new directory.
    Stage { input: PathBuf, directory: PathBuf },
    /// Check database readiness through the API.
    Health(Remote),
    /// Read active edition metadata through the API.
    Edition(Remote),
    /// Search active addresses.
    Search(Query),
    /// Validate a postal address.
    Validate(Exact),
}

#[derive(Subcommand)]
enum Configuration {
    /// Validate service settings and credential access.
    Check(Server),
}

#[derive(Subcommand)]
enum Dataset {
    /// Read selected edition metadata through the HTTP API.
    Status(Remote),
    /// List at most 100 editions after the given attempt.
    List {
        #[arg(required_unless_present = "config", conflicts_with = "config")]
        database: Option<String>,
        #[arg(long)]
        config: Option<PathBuf>,
        #[arg(long, default_value_t=0, value_parser=clap::value_parser!(i64).range(0..))]
        after: i64,
    },
    /// Verify every retained field against its publication receipt.
    #[cfg(any(feature = "sqlite", feature = "postgres"))]
    Verify {
        sha256: String,
        #[arg(long)]
        config: PathBuf,
    },
    /// Activate a retained edition if the expected digest is still active.
    Activate {
        #[arg(value_name = "DATABASE_OR_SHA256")]
        first: String,
        #[arg(required_unless_present = "config", conflicts_with = "config")]
        sha256: Option<String>,
        #[arg(long)]
        config: Option<PathBuf>,
        #[arg(long)]
        expect_active: String,
        /// Also reject intervening selections, including a return to the same digest.
        #[arg(long, value_parser=clap::value_parser!(i64).range(0..))]
        expect_generation: Option<i64>,
    },
    /// Inspect an edition for pruning. Applying requires the current active digest.
    Prune {
        #[arg(value_name = "DATABASE_OR_SHA256")]
        first: String,
        #[arg(required_unless_present = "config", conflicts_with = "config")]
        sha256: Option<String>,
        #[arg(long)]
        config: Option<PathBuf>,
        #[arg(long, requires = "expect_active")]
        apply: bool,
        #[arg(long, requires = "apply")]
        expect_active: Option<String>,
        /// Generation inspected with dataset list.
        #[arg(long, requires = "apply", value_parser=clap::value_parser!(i64).range(0..))]
        expect_generation: Option<i64>,
    },
}

#[derive(clap::Args)]
struct Remote {
    #[arg(
        long,
        env = "SWISS_ADDRESS_API_URL",
        default_value = "http://127.0.0.1:8786/api/v1"
    )]
    url: String,
}

#[derive(clap::Args)]
struct Server {
    #[arg(long)]
    config: Option<PathBuf>,
    #[arg(long)]
    listen: Option<std::net::SocketAddr>,
    #[arg(long, conflicts_with = "no_demo")]
    demo: bool,
    #[arg(long)]
    no_demo: bool,
}

impl Server {
    fn run(self, mode: config::Mode) -> Result<(), Box<dyn Error>> {
        let demo = if self.demo {
            Some(true)
        } else if self.no_demo {
            Some(false)
        } else {
            None
        };
        let config = config::settings(
            self.config.map(Into::into),
            self.listen.map(|v| v.to_string().into()),
            demo,
            mode,
            |k| std::env::var_os(k),
        )?;
        swiss_address_service::serve(config)
    }
}

#[derive(clap::Args)]
struct Query {
    #[command(flatten)]
    remote: Remote,
    #[arg(long)]
    postcode: Option<String>,
    #[arg(long)]
    locality: Option<String>,
    #[arg(long)]
    street: Option<String>,
    #[arg(long)]
    house: Option<String>,
}

#[derive(clap::Args)]
struct Exact {
    #[command(flatten)]
    remote: Remote,
    #[arg(long)]
    postcode: String,
    #[arg(long)]
    locality: String,
    #[arg(long)]
    street: String,
    #[arg(long)]
    house: Option<String>,
}

impl Query {
    fn fetch(self, endpoint: Endpoint) -> Result<(), Box<dyn Error>> {
        let fields = [
            ("postcode", self.postcode.as_deref()),
            ("locality", self.locality.as_deref()),
            ("street", self.street.as_deref()),
            ("house", self.house.as_deref()),
        ];
        let fields: Vec<_> = fields
            .into_iter()
            .filter_map(|(k, v)| Some((k, v?)))
            .collect();
        self.remote.get(endpoint, &fields)
    }
}

impl Remote {
    fn get(&self, endpoint: Endpoint, fields: &[(&str, &str)]) -> Result<(), Box<dyn Error>> {
        let result = Client::new(&self.url)?.get(endpoint, fields)?;
        writeln!(io::stdout().lock(), "{result:#}")?;
        Ok(())
    }
}

#[cfg(any(feature = "sqlite", feature = "postgres"))]
fn portable(path: PathBuf) -> Result<config::Config, Box<dyn Error>> {
    let settings = config::settings(Some(path.into()), None, None, config::Mode::Check, |key| {
        std::env::var_os(key)
    })?;
    if matches!(settings.backend, config::Backend::Db2) {
        return Err("Use the positional database name for Db2 administration.".into());
    }
    Ok(settings)
}

fn run(command: Command) -> Result<(), Box<dyn Error>> {
    match command {
        #[cfg(any(feature = "sqlite", feature = "postgres"))]
        Command::Migrate {
            config: Some(path),
            database: None,
        } => Ok(swiss_address_directory::migrate(&portable(path)?)?),
        Command::Migrate {
            database: Some(database),
            ..
        } => Ok(swiss_address_db2::Owner::connect(&database)?.migrate()?),
        Command::Migrate { .. } => Err("Select a supported backend and database.".into()),
        Command::VerifyPublish { database } => Ok(swiss_address_import::verify_publish(&database)?),
        Command::RefreshStats { database } => {
            Ok(swiss_address_import::refresh_statistics(&database)?)
        }
        #[cfg(any(feature = "sqlite", feature = "postgres"))]
        Command::Import {
            database: None,
            config: Some(file),
            archive: Some(path),
            expected_sha256,
            work_parent: None,
            batch_size: None,
            recover: None,
        } => {
            let result = swiss_address_directory::import(
                &portable(file)?,
                &path,
                expected_sha256.as_deref(),
            )?;
            Ok(writeln!(io::stdout().lock(), "{result}")?)
        }
        Command::Import {
            database: Some(database),
            archive: Some(path),
            expected_sha256,
            work_parent,
            config,
            batch_size,
            recover: None,
        } => {
            let defaults = config::import_settings(config.map(Into::into))?;
            let parent = work_parent
                .or(defaults.work_parent)
                .ok_or("select a private --work-parent or configure import.work_parent")?;
            let batch = batch_size
                .or(defaults.batch_size)
                .map_or(5000, std::num::NonZeroU16::get);
            Ok(swiss_address_import::import_verified(
                &database,
                &path,
                &parent,
                batch,
                expected_sha256.as_deref(),
            )?)
        }
        Command::Import {
            database: Some(database),
            recover: Some(run),
            config,
            ..
        } => {
            config::import_settings(config.map(Into::into))?;
            Ok(swiss_address_import::recover(&database, &run)?)
        }
        Command::Import { .. } => Err(
            "select a supported backend. Work parent, batch size and recovery are Db2-only".into(),
        ),
        Command::Dataset { action } => {
            use swiss_address_db2::{EditionAction, Owner};
            match action {
                Dataset::Status(remote) => remote.get(Endpoint::Edition, &[]),
                #[cfg(any(feature = "sqlite", feature = "postgres"))]
                Dataset::List {
                    database: None,
                    config: Some(path),
                    after,
                } => {
                    let result = swiss_address_directory::list(&portable(path)?, after)?;
                    Ok(writeln!(io::stdout().lock(), "{result}")?)
                }
                #[cfg(any(feature = "sqlite", feature = "postgres"))]
                Dataset::Verify { sha256, config } => Ok(swiss_address_directory::verify(
                    &portable(config)?,
                    &sha256,
                )?),
                #[cfg(any(feature = "sqlite", feature = "postgres"))]
                Dataset::Activate {
                    first,
                    sha256: None,
                    config: Some(path),
                    expect_active,
                    expect_generation,
                } => Ok(swiss_address_directory::activate(
                    &portable(path)?,
                    &first,
                    &expect_active,
                    expect_generation,
                )?),
                #[cfg(any(feature = "sqlite", feature = "postgres"))]
                Dataset::Prune {
                    first,
                    sha256: None,
                    config: Some(path),
                    expect_active,
                    expect_generation,
                    ..
                } => {
                    let result = swiss_address_directory::prune(
                        &portable(path)?,
                        &first,
                        expect_active.as_deref(),
                        expect_generation,
                    )?;
                    Ok(writeln!(io::stdout().lock(), "{result}")?)
                }
                Dataset::List {
                    database: Some(database),
                    after,
                    ..
                } => Ok(Owner::connect(&database)?.edition(EditionAction::List(after))?),
                Dataset::Activate {
                    first: database,
                    sha256: Some(sha256),
                    config: None,
                    expect_active,
                    expect_generation,
                } => Ok(Owner::connect(&database)?.edition(EditionAction::Activate {
                    target: &sha256,
                    generation: expect_generation,
                    expected: &expect_active,
                })?),
                Dataset::Prune {
                    first: database,
                    sha256: Some(sha256),
                    config: None,
                    expect_active,
                    expect_generation,
                    ..
                } => Ok(Owner::connect(&database)?.edition(EditionAction::Prune {
                    target: &sha256,
                    generation: expect_generation,
                    expected: expect_active.as_deref(),
                })?),
                _ => Err("Select a supported backend and database.".into()),
            }
        }
        Command::Serve(s) => s.run(config::Mode::Serve),
        Command::ConfigCheck(s)
        | Command::Config {
            action: Configuration::Check(s),
        } => s.run(config::Mode::Check),
        Command::Doctor(s) => s.run(config::Mode::Doctor),
        Command::Health(r) => r.get(Endpoint::Ready, &[]),
        Command::Edition(r) => r.get(Endpoint::Edition, &[]),
        Command::Search(q) => q.fetch(Endpoint::Search),
        Command::Validate(q) => Query {
            remote: q.remote,
            postcode: Some(q.postcode),
            locality: Some(q.locality),
            street: Some(q.street),
            house: q.house,
        }
        .fetch(Endpoint::Validate),
        Command::Inspect { input } => {
            let report = if input.as_os_str() == "-" {
                inspect(io::stdin().lock())?
            } else {
                inspect(BufReader::new(File::open(input)?))?
            };
            Ok(write!(io::stdout().lock(), "{report}")?)
        }
        Command::InspectArchive { input } => Ok(write!(
            io::stdout().lock(),
            "{}",
            archive::inspect_archive(&input)?
        )?),
        Command::Stage { input, directory } => Ok(write!(
            io::stdout().lock(),
            "{}",
            stage::stage_archive(&input, &directory)?
        )?),
    }
}

fn main() -> ExitCode {
    let cli = Cli::parse();
    // IBM creates its own MESSAGES files. Set the mask before spawning threads or utilities.
    if matches!(
        cli.command,
        Command::Import { .. } | Command::RefreshStats { .. }
    ) {
        rustix::process::umask(rustix::fs::Mode::RWXG | rustix::fs::Mode::RWXO);
    }
    // Limit diagnostics to application targets. Driver and transport logs can contain input.
    use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt};
    let targets =
        tracing_subscriber::filter::Targets::new().with_target("swiss_address", cli.log_level);
    tracing_subscriber::registry()
        .with(targets)
        .with(
            tracing_subscriber::fmt::layer()
                .with_writer(std::io::stderr)
                .without_time()
                .with_level(false)
                .with_target(false),
        )
        .init();
    match run(cli.command) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("swiss-address: {e}");
            ExitCode::FAILURE
        }
    }
}
