//! Exercise the Linux driver-manager boundary without a DSN or database.
use odbc_api::{ConnectionOptions, Environment, Error};

#[test]
fn missing_driver_returns_a_manager_diagnostic() -> Result<(), Error> {
    let environment = Environment::new()?;
    let options = ConnectionOptions {
        login_timeout_sec: Some(3),
        ..Default::default()
    };
    // /dev/null is a character device. No shared library can exist below it.
    let connection = environment
        .connect_with_connection_string("Driver=/dev/null/swiss-address-test-driver.so;", options);
    match connection {
        Err(Error::Diagnostics { record, function }) => {
            assert_eq!(function, "SQLDriverConnect");
            assert_eq!(record.state.as_str(), "01000");
        }
        Err(error) => return Err(error),
        Ok(_) => panic!("an absent driver unexpectedly opened a connection"),
    }
    Ok(())
}
