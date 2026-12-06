//! Child process for the CHADDRT crash/commit visibility test.
use odbc_api::{ConnectionOptions, Cursor, Environment, parameter::VarCharArray};
use std::{
    error::Error,
    io::{self, Write},
    process::ExitCode,
};

fn write() -> Result<(), Box<dyn Error>> {
    let id: i64 = std::env::args()
        .nth(1)
        .ok_or("missing attempt id")?
        .parse()?;
    let env = Environment::new()?;
    let conn = env.connect(
        "CHADDRT",
        "",
        "",
        ConnectionOptions {
            login_timeout_sec: Some(5),
            ..Default::default()
        },
    )?;
    let identity = conn.execute(
        "VALUES (RTRIM(CURRENT SERVER) || '/' || RTRIM(CURRENT USER))",
        (),
        Some(5),
    )?;
    let mut cursor = identity.ok_or("missing identity result")?;
    let mut text = VarCharArray::<64>::default();
    cursor
        .next_row()?
        .ok_or("missing identity")?
        .get_data(1, &mut text)?;
    if text.as_bytes() != Some(b"CHADDRT/CHADDRW") {
        return Err("expected dedicated CHADDRT writer".into());
    }
    drop(cursor);
    conn.set_autocommit(false)?;
    let mut insert = conn.prepare(
        "INSERT INTO chaddr.r00(attempt_id,record_no,vdat,zcode)
        SELECT attempt_id,1,effective_date,edition_code FROM chaddr.attempt
        WHERE attempt_id=? AND member_name='synthetic-interrupt' AND state='STAGING'",
    )?;
    insert.set_query_timeout_sec(10)?;
    insert.execute(&id)?;
    if insert.row_count()? != Some(1) {
        return Err("open synthetic attempt required".into());
    }
    drop(insert);
    println!("staged");
    io::stdout().flush()?;
    let mut action = String::new();
    io::stdin().read_line(&mut action)?;
    match action.trim() {
        "commit" => conn.commit()?,
        "rollback" => conn.rollback()?,
        _ => return Err("expected explicit transaction ending".into()),
    }
    Ok(())
}

fn main() -> ExitCode {
    match write() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Synthetic transaction failed: {error}");
            ExitCode::FAILURE
        }
    }
}
