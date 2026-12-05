use std::env;
use std::error::Error;
use std::fs::File;
use std::io::{self, BufReader, Write};
use std::process::ExitCode;
use swiss_address::inspect;

fn run() -> Result<(), Box<dyn Error>> {
    let mut args = env::args_os().skip(1);
    if args.next().as_deref() != Some("inspect".as_ref()) {
        return Err("usage: swiss-address inspect <member-file|->".into());
    }
    let path = args.next().ok_or("expected a member path or - for stdin")?;
    if args.next().is_some() {
        return Err("expected exactly one input member".into());
    }
    let report = if path == "-" {
        inspect(io::stdin().lock())?
    } else {
        inspect(BufReader::new(File::open(path)?))?
    };
    let mut output = io::stdout().lock();
    write!(output, "{report}")?;
    output.flush()?;
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            let mut stderr = io::stderr().lock();
            let _ = writeln!(stderr, "swiss-address: {error}");
            ExitCode::FAILURE
        }
    }
}
