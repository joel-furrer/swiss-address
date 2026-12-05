use std::env;
use std::error::Error;
use std::fs::File;
use std::io::{self, BufReader, Write};
use std::path::Path;
use std::process::ExitCode;
use swiss_address::{archive::inspect_archive, inspect};

const USAGE: &str =
    "usage: swiss-address inspect <member-file|-> or swiss-address inspect-archive <archive.zip>";

fn run() -> Result<(), Box<dyn Error>> {
    let mut args = env::args_os().skip(1);
    let command = args.next().ok_or(USAGE)?;
    let path = args.next().ok_or(USAGE)?;
    if args.next().is_some() {
        return Err(USAGE.into());
    }
    let mut output = io::stdout().lock();
    match command.to_str() {
        Some("inspect-archive") => write!(output, "{}", inspect_archive(Path::new(&path))?)?,
        Some("inspect") => {
            let report = if path == "-" {
                inspect(io::stdin().lock())?
            } else {
                inspect(BufReader::new(File::open(path)?))?
            };
            write!(output, "{report}")?;
        }
        _ => return Err(USAGE.into()),
    }
    output.flush()?;
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            let _ = writeln!(io::stderr().lock(), "swiss-address: {error}");
            ExitCode::FAILURE
        }
    }
}
