use std::{
    fs,
    path::Path,
    process::{Command, Output},
};

fn run(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_swiss-address"))
        .args(args)
        .env_remove("SWISS_ADDRESS_CONFIG")
        .env_remove("SWISS_ADDRESS_WORK_PARENT")
        .env_remove("SWISS_ADDRESS_BATCH_SIZE")
        .env_remove("SWISS_ADDRESS_LOG")
        .output()
        .unwrap()
}

#[test]
fn rejects_unsafe_or_inconsistent_arguments_before_connecting() {
    for args in [
        vec!["dataset", "prune", "CHADDRT", "digest", "--apply"],
        vec![
            "dataset",
            "prune",
            "CHADDRT",
            "digest",
            "--expect-active",
            "old",
        ],
        vec![
            "import",
            "CHADDRT",
            "--recover",
            "run",
            "--archive",
            "archive",
        ],
        vec![
            "import",
            "CHADDRT",
            "--archive",
            "archive",
            "--batch-size",
            "0",
        ],
        vec!["dataset", "list", "CHADDRT", "--after", "-1"],
    ] {
        assert_eq!(run(&args).status.code(), Some(2));
    }
    let invalid = run(&["migrate", "bad;db"]);
    assert_eq!(invalid.status.code(), Some(1));
    assert!(
        String::from_utf8_lossy(&invalid.stderr)
            .contains("explicitly selected SwissAddress database")
    );
}

#[test]
fn import_uses_cli_then_environment_then_file_for_work_directory() {
    let root = tempfile::tempdir().unwrap();
    let parents = ["file", "env", "cli"].map(|n| root.path().join(n));
    for dir in &parents {
        fs::create_dir(dir).unwrap();
    }
    let config = root.path().join("settings.toml");
    fs::write(
        &config,
        format!(
            "[import]\nwork_parent='{}'\nbatch_size=13\n",
            parents[0].display()
        ),
    )
    .unwrap();
    for (i, expected) in parents.iter().enumerate() {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_swiss-address"));
        cmd.args(["import", "CHADDRT", "--archive", "missing.zip", "--config"])
            .arg(&config)
            .env_remove("SWISS_ADDRESS_ADMIN_DATABASE")
            .env_remove("SWISS_ADDRESS_STATS_HELPER")
            .env_remove("SWISS_ADDRESS_WORK_PARENT")
            .env_remove("SWISS_ADDRESS_BATCH_SIZE");
        if i > 0 {
            cmd.env("SWISS_ADDRESS_WORK_PARENT", &parents[1]);
        }
        if i == 2 {
            cmd.arg("--work-parent").arg(&parents[2]);
        }
        let result = cmd.output().unwrap();
        assert_eq!(result.status.code(), Some(1));
        let output = String::from_utf8(result.stdout).unwrap();
        let run = Path::new(
            output
                .trim_end()
                .strip_prefix("private_import_directory=")
                .unwrap(),
        );
        assert_eq!(run.parent(), Some(expected.as_path()));
        assert!(!run.join("attempt").exists());
    }
}

#[test]
fn positional_db2_import_and_recovery_reject_conflicting_targets_before_staging() {
    let root = tempfile::tempdir().unwrap();
    let file = root.path().join("settings.toml");
    let private = root.path().join("work");
    fs::create_dir(&private).unwrap();
    for target in [
        "backend='sqlite'\nsqlite_path='/tmp/db'",
        "postgres_host='/run/postgresql'",
    ] {
        fs::write(&file, target).unwrap();
        for action in ["--recover", "--archive"] {
            let result = run(&[
                "import",
                "CHADDRT",
                action,
                "missing",
                "--config",
                file.to_str().unwrap(),
                "--work-parent",
                private.to_str().unwrap(),
            ]);
            assert_eq!(result.status.code(), Some(1));
            assert!(String::from_utf8_lossy(&result.stderr).contains("backend for positional Db2"));
            assert!(result.stdout.is_empty());
            assert_eq!(fs::read_dir(&private).unwrap().count(), 0);
        }
    }
}

fn isolated_cli() -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_swiss-address"));
    command.env_clear();
    if let Some(profile) = std::env::var_os("LLVM_PROFILE_FILE") {
        command.env("LLVM_PROFILE_FILE", profile);
    }
    command
}

#[test]
fn db2_administration_refuses_an_unselected_alias_before_access() {
    let digest = "a".repeat(64);
    let other = "TESTALT";
    for args in [
        vec!["migrate", other],
        vec!["dataset", "list", other],
        vec![
            "dataset",
            "activate",
            other,
            &digest,
            "--expect-active",
            &digest,
        ],
        vec![
            "dataset",
            "prune",
            other,
            &digest,
            "--apply",
            "--expect-active",
            &digest,
        ],
        vec![
            "import",
            other,
            "--archive",
            "absent.zip",
            "--work-parent",
            "absent",
        ],
        vec!["import", other, "--recover", "absent"],
        vec!["refresh-stats", other],
        vec!["verify-publish", other],
    ] {
        let result = isolated_cli()
            .args(&args)
            .env("SWISS_ADDRESS_ADMIN_DATABASE", "CHADDRT")
            .output()
            .unwrap();
        assert_eq!(result.status.code(), Some(1), "{args:?}");
        assert!(result.stdout.is_empty());
        assert!(
            String::from_utf8_lossy(&result.stderr)
                .contains("explicitly selected SwissAddress database"),
            "{args:?}"
        );
    }
}

#[test]
fn bounds_credentials_by_bytes_and_keeps_them_out_of_diagnostics() {
    let root = tempfile::tempdir().unwrap();
    let path = root.path().join("password");
    let check = |data: &[u8]| {
        fs::write(&path, data).unwrap();
        isolated_cli()
            .args(["config", "check", "--no-demo"])
            .env("SWISS_ADDRESS_PASSWORD_FILE", &path)
            .output()
            .unwrap()
    };
    let secret = "é".repeat(2048);
    for ending in ["", "\n", "\r\n"] {
        let result = check(format!("{secret}{ending}").as_bytes());
        assert!(result.status.success());
        assert_eq!(result.stdout, b"Configuration valid\n");
        assert!(result.stderr.is_empty());
    }
    for invalid in [b'x', 0xff, b'\r', 0] {
        let mut data = secret.as_bytes().to_vec();
        data.push(invalid);
        let result = check(&data);
        assert_eq!(result.status.code(), Some(1));
        assert!(result.stdout.is_empty());
        let error = String::from_utf8(result.stderr).unwrap();
        assert!(error.contains("password_file") && !error.contains('é'));
    }
}
