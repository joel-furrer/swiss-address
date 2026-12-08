use std::{
    io::{BufRead, BufReader, Write},
    net::TcpListener,
    thread,
};
use swiss_address_client::{Client, ClientError, Outcome};

#[test]
fn decodes_an_ambiguous_address_and_distinguishes_an_unavailable_directory() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    let base = format!("http://{}/api/v1/", listener.local_addr().unwrap());
    let server = thread::spawn(move || {
        let candidate = serde_json::json!({"id":"1","postcode":"1234","locality":"Test","street":"Rue d’Essai","house":"1","canton":"VD"});
        let mut second = candidate.clone();
        second["id"] = "2".into();
        let matches = serde_json::json!({"outcome":"multiple","truncated":false,"addresses":[candidate,second],
            "edition":{"id":"a".repeat(64),"records":10,"code":"000001","effective_date":"20500101"}});
        for (status, data) in [
            ("200 OK", matches),
            (
                "503 Service Unavailable",
                serde_json::json!({"error":"unavailable"}),
            ),
        ] {
            let (mut socket, _) = listener.accept().unwrap();
            let mut request = BufReader::new(&socket);
            let mut line = String::new();
            request.read_line(&mut line).unwrap();
            assert!(line.starts_with("GET /api/v1/validate?postcode=1234&locality=Test&street="));
            assert!(line.contains("Rue+d%E2%80%99Essai"));
            loop {
                line.clear();
                assert!(request.read_line(&mut line).unwrap() > 0);
                if line == "\r\n" {
                    break;
                }
            }
            let body = data.to_string();
            write!(socket,"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len()).unwrap();
        }
    });
    let client = Client::new(&base).unwrap();
    let validate = || client.validate("1234", "Test", "Rue d’Essai", "1");
    let result = validate().unwrap();
    assert_eq!(result.outcome, Outcome::Multiple);
    assert_eq!(result.addresses.len(), 2);
    assert!(matches!(validate(), Err(ClientError::Status(503))));
    server.join().unwrap();
}
