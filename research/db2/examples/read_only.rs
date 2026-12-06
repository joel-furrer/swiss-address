//! Operator-invoked compatibility probe for a dedicated SwissAddress test DSN.
use std::env;
use std::process::ExitCode;

use odbc_api::parameter::VarCharArray;
use odbc_api::{ConnectionOptions, Cursor, Environment, Error, IntoParameter};

fn required(name: &str) -> Result<String, String> {
    env::var(name)
        .ok()
        .filter(|value| !value.is_empty())
        .ok_or_else(|| format!("missing {name} for the dedicated test database"))
}

// Driver messages can contain connection attributes. Preserve the function and
// SQLSTATE for diagnosis without forwarding a raw diagnostic to the terminal.
fn diagnostic(error: Error) -> String {
    match error {
        Error::Diagnostics { record, function } => {
            let state = record.state.as_str().trim();
            if state.is_empty() {
                format!(
                    "{function} failed without SQLSTATE (native code {})",
                    record.native_error
                )
            } else {
                format!(
                    "{function} returned SQLSTATE {state} (native code {})",
                    record.native_error
                )
            }
        }
        _ => "ODBC operation failed without a driver diagnostic".to_owned(),
    }
}

fn check_scalar(result: Option<impl Cursor>, expected: Option<&str>) -> Result<(), String> {
    let mut cursor = result.ok_or("expected a one-column result set")?;
    let mut value = VarCharArray::<256>::default();
    cursor
        .next_row()
        .map_err(diagnostic)?
        .ok_or("expected a result row")?
        .get_data(1, &mut value)
        .map_err(diagnostic)?;
    if !value.is_complete() || value.as_bytes() != expected.map(str::as_bytes) {
        return Err("scalar result differed or was truncated".to_owned());
    }
    if cursor.next_row().map_err(diagnostic)?.is_some() {
        return Err("expected exactly one row".to_owned());
    }
    Ok(())
}

fn probe() -> Result<(), String> {
    let dsn = required("SWISSADDRESS_TEST_DSN")?;
    let server = required("SWISSADDRESS_TEST_SERVER")?;
    if dsn != "CHADDRT" || server != "CHADDRT" {
        return Err("both the test DSN and expected database must be CHADDRT".to_owned());
    }
    let (user, password) = if env::var("SWISSADDRESS_LOCAL_AUTH").as_deref() == Ok("1") {
        (String::new(), String::new())
    } else {
        (
            required("SWISSADDRESS_TEST_USER")?,
            required("SWISSADDRESS_TEST_PASSWORD")?,
        )
    };
    let environment = Environment::new().map_err(diagnostic)?;
    let connection = environment
        .connect(
            &dsn,
            &user,
            &password,
            ConnectionOptions {
                login_timeout_sec: Some(5),
                ..Default::default()
            },
        )
        .map_err(diagnostic)?;
    let dbms = connection
        .database_management_system_name()
        .map_err(diagnostic)?;
    if !dbms.to_ascii_uppercase().starts_with("DB2") {
        return Err("expected an IBM Db2 driver/server".to_owned());
    }
    check_scalar(
        connection
            .execute("VALUES CURRENT SERVER", (), Some(5))
            .map_err(diagnostic)?,
        Some(&server),
    )
    .map_err(|e| format!("dedicated test server identity: {e}"))?;
    let mut statement = connection
        .prepare("VALUES CAST(? AS VARCHAR(128))")
        .map_err(diagnostic)?;
    statement.set_query_timeout_sec(5).map_err(diagnostic)?;
    for sample in [Some("Testrüe d'École"), Some(""), None] {
        let parameter = sample.into_parameter();
        check_scalar(statement.execute(&parameter).map_err(diagnostic)?, sample)?;
    }
    // An echo alone can hide a symmetric client/server encoding error.
    let accented = "é".into_parameter();
    check_scalar(
        connection
            .execute("VALUES HEX(CAST(? AS VARCHAR(16)))", &accented, Some(5))
            .map_err(diagnostic)?,
        Some("C3A9"),
    )
    .map_err(|e| format!("server UTF-8 bytes: {e}"))?;
    println!("Verified CHADDRT and prepared round trips of bound text, empty string and NULL.");
    Ok(())
}

fn main() -> ExitCode {
    match probe() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Db2 compatibility probe: {error}");
            ExitCode::FAILURE
        }
    }
}
