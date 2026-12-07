use std::process::{Command, Stdio};
const HEADER: &[u8] = b"00;20440229;000007\r\n";
const ROUTE: &[u8] = b"08;1;123400;123400;0;0;0;\r\n";

#[test]
fn cli_reports_only_complete_results() {
    use std::io::Write;
    let run = |input: &[u8]| {
        let mut child = Command::new(env!("CARGO_BIN_EXE_swiss-address"))
            .args(["inspect", "-"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(input).unwrap();
        child.wait_with_output().unwrap()
    };
    let good = run(&[HEADER, ROUTE].concat());
    assert!(good.status.success());
    assert!(
        String::from_utf8(good.stdout)
            .unwrap()
            .contains("records=2\n")
    );
    let bad = run(&[HEADER, ROUTE, b"07;private\r\n"].concat());
    assert!(!bad.status.success());
    assert!(bad.stdout.is_empty());
    let diagnostic = String::from_utf8(bad.stderr).unwrap();
    assert!(diagnostic.contains("record 3"));
    assert!(!diagnostic.contains("private"));
}
