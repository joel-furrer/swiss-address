//! Bound control-plane calls for the SwissAddress import utilities on Rocky.
#[path = "import-control/editions.rs"]
mod editions;
use odbc_api::parameter::{Out, VarCharArray};
use odbc_api::{ConnectionOptions, Cursor, Environment, Error, IntoParameter};
use std::env;
use std::process::ExitCode;

fn diagnostic(error: Error) -> String {
    match error {
        Error::Diagnostics { record, function } => format!(
            "{function}: SQLSTATE {} (native {})",
            record.state.as_str(),
            record.native_error
        ),
        error => format!("ODBC: {error}"),
    }
}

fn scalar(result: Option<impl Cursor>) -> Result<String, String> {
    let mut cursor = result.ok_or("missing result set")?;
    let mut value = VarCharArray::<32>::default();
    cursor
        .next_row()
        .map_err(diagnostic)?
        .ok_or("expected one result row")?
        .get_data(1, &mut value)
        .map_err(diagnostic)?;
    if !value.is_complete() || cursor.next_row().map_err(diagnostic)?.is_some() {
        return Err("unexpected scalar result".into());
    }
    let bytes = value.as_bytes().ok_or("unexpected NULL result")?;
    Ok(std::str::from_utf8(bytes)
        .map_err(|_| "non-UTF8 scalar result")?
        .trim_end()
        .to_owned())
}

fn control() -> Result<(), String> {
    let args: Vec<_> = env::args().skip(1).collect();
    let [db, op, rest @ ..] = args.as_slice() else {
        return Err("expected database and operation".into());
    };
    let configured = env::var("SWISS_ADDRESS_ADMIN_DATABASE").ok();
    let valid = !db.is_empty()
        && db.len() <= 8
        && db.starts_with(|c: char| c.is_ascii_uppercase())
        && db
            .bytes()
            .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_');
    if !valid
        || !configured
            .as_deref()
            .map_or(matches!(db.as_str(), "CHADDR" | "CHADDRT"), |v| v == db)
    {
        return Err("expected an isolated SwissAddress database".into());
    }
    let identity = if op == "dataset" {
        "CHADDRM"
    } else {
        "CHADDRW"
    };
    let env = Environment::new().map_err(diagnostic)?;
    let connection = env
        .connect(
            db,
            "",
            "",
            ConnectionOptions {
                login_timeout_sec: Some(10),
                ..Default::default()
            },
        )
        .map_err(diagnostic)?;
    if scalar(
        connection
            .execute("VALUES CURRENT SERVER", (), Some(10))
            .map_err(diagnostic)?,
    )? != *db
        || scalar(
            connection
                .execute("VALUES SESSION_USER", (), Some(10))
                .map_err(diagnostic)?,
        )? != identity
    {
        return Err("unexpected database or importer identity".into());
    }
    match (op.as_str(), rest) {
        ("dataset", args) => editions::run(&connection, args)?,
        ("routing-count", [id]) => {
            let id: i64 = id.parse().map_err(|_| "invalid attempt ID")?;
            let count = scalar(connection.execute(
                "SELECT TRIM(CHAR(occurrences)) FROM chaddr.audit WHERE attempt_id=? AND rule='ROUTE_APLZ_DIFFERENT'",
                &id, Some(15)).map_err(diagnostic)?)?;
            println!(
                "{}",
                count.parse::<u64>().map_err(|_| "invalid audit count")?
            );
        }
        ("build", [id]) => {
            let id: i64 = id.parse().map_err(|_| "invalid attempt ID")?;
            connection
                .execute(
                    "CALL chaddr.record_import_build(?,?,?)",
                    (&id, &env!("CARGO_PKG_VERSION").into_parameter(), &6_i32),
                    Some(15),
                )
                .map_err(diagnostic)?;
        }
        ("begin", [archive, member, name, date, code, count]) => {
            let count: i64 = count.parse().map_err(|_| "invalid record count")?;
            let mut attempt_id = 0_i64;
            let mut disposition = VarCharArray::<32>::default();
            let mut stmt = connection
                .prepare("CALL CHADDR.BEGIN_IMPORT(?,?,?,?,?,?,?,?)")
                .map_err(diagnostic)?;
            stmt.set_query_timeout_sec(60).map_err(diagnostic)?;
            stmt.execute((
                &archive.as_str().into_parameter(),
                &member.as_str().into_parameter(),
                &name.as_str().into_parameter(),
                &date.as_str().into_parameter(),
                &code.as_str().into_parameter(),
                &count,
                Out(&mut attempt_id),
                Out(&mut disposition),
            ))
            .map_err(diagnostic)?;
            let disposition = disposition
                .as_bytes()
                .and_then(|b| std::str::from_utf8(b).ok())
                .map(str::trim_end);
            match disposition {
                Some(value @ ("NEW" | "PUBLISHED")) if attempt_id > 0 => {
                    println!("{attempt_id} {value}")
                }
                _ => return Err("unexpected attempt creation result".into()),
            }
        }
        ("provenance", [id, archive, member, source, archive_bytes, member_bytes]) => {
            let id: i64 = id.parse().map_err(|_| "invalid attempt ID")?;
            let archive_bytes: i64 = archive_bytes
                .parse()
                .map_err(|_| "invalid archive length")?;
            let member_bytes: i64 = member_bytes.parse().map_err(|_| "invalid member length")?;
            connection
                .execute(
                    "CALL CHADDR.REGISTER_INPUT(?,?,?,?,?,?)",
                    (
                        &id,
                        &archive.as_str().into_parameter(),
                        &member.as_str().into_parameter(),
                        &source.as_str().into_parameter(),
                        &archive_bytes,
                        &member_bytes,
                    ),
                    Some(30),
                )
                .map_err(diagnostic)?;
        }
        ("fail", [id, diagnostic_text]) => {
            let id: i64 = id.parse().map_err(|_| "invalid attempt ID")?;
            if diagnostic_text.len() > 512
                || diagnostic_text.is_empty()
                || !diagnostic_text
                    .bytes()
                    .all(|byte| byte.is_ascii_graphic() || byte == b' ')
            {
                return Err("invalid failure diagnostic".into());
            }
            connection
                .execute(
                    "CALL CHADDR.FAIL_IMPORT(?,?)",
                    (&id, &diagnostic_text.as_str().into_parameter()),
                    Some(30),
                )
                .map_err(diagnostic)?;
        }
        ("publish" | "state", [id]) => {
            let id: i64 = id.parse().map_err(|_| "invalid attempt ID")?;
            match op.as_str() {
                "publish" => {
                    connection
                        .execute("CALL CHADDR.PUBLISH(?)", &id, Some(1800))
                        .map_err(diagnostic)?;
                }
                _ => println!(
                    "{}",
                    scalar(
                        connection
                            .execute(
                                "SELECT STATE FROM CHADDR.ATTEMPT WHERE ATTEMPT_ID=?",
                                &id,
                                Some(15)
                            )
                            .map_err(diagnostic)?
                    )?
                ),
            }
        }
        _ => return Err("unknown import-control operation or arguments".into()),
    }
    Ok(())
}

fn main() -> ExitCode {
    match control() {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("import-control: {message}");
            ExitCode::FAILURE
        }
    }
}
