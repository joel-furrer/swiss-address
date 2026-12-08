//! Run with the API base URL and an address supplied by the caller.
use std::error::Error;
use swiss_address_client::{Client, Outcome};
fn run() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let [base, postcode, locality, street, house] = args.as_slice() else {
        return Err("expected API_BASE POSTCODE LOCALITY STREET HOUSE".into());
    };
    let client = Client::new(base)?;
    let result = client.validate(postcode, locality, street, house)?;
    println!(
        "Edition {} effective {}",
        result.edition.id, result.edition.effective_date
    );
    match result.outcome {
        Outcome::None => println!("No matching entrance"),
        Outcome::Unique => println!("One matching entrance"),
        Outcome::Multiple => println!("Choose an entrance from the candidates"),
    }
    for address in result.addresses {
        println!(
            "{}: {} {} {} {}",
            address.id, address.street, address.house, address.postcode, address.locality
        );
    }
    Ok(())
}

fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("Validation unavailable: {err}");
            std::process::ExitCode::FAILURE
        }
    }
}
