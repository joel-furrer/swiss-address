# Try SwissAddress with sample data

Start a private SQLite directory, search it and validate an address. This exercise uses 41 invented records. You need no postal delivery, IBM software or external database.

Use **Bash on x86_64 Linux** with Git and Nix flakes. Keep port 8786 free on loopback. Start a fresh shell without `SWISS_ADDRESS_*` overrides. These commands pin the unreleased software.

## 1. Get the CLI and test data

Run as an ordinary user in a directory where you can create a checkout.

```bash
set -eu
umask 077
git clone https://github.com/joel-furrer/swiss-address.git
cd swiss-address
git switch --detach 6e970a59883b04601518c8cf62d76d4e3b80a7e0
app=$(nix build --no-update-lock-file --no-link --print-out-paths .#swiss-address-sqlite)/bin/swiss-address
"$app" --version
state=$(mktemp -d "$HOME/swiss-demo.XXXXXXXX")
digest=$(nix shell --inputs-from . nixpkgs#python3 -c python3 -B \
    acceptance/db2_fixture.py --write "$state/sample.zip")
```

Expect `swiss-address 0.3.0`. The fixture generator only creates a ZIP. Python is a test tool here.

## 2. Import and start the service

Stay in the same shell. The following commands use a new private directory outside the checkout.

```bash
cd "$state"
printf 'backend = "sqlite"\nsqlite_path = "%s/directory.db"\n' "$PWD" > reader.toml
"$app" migrate --config reader.toml
"$app" import --config reader.toml --archive sample.zip --expected-sha256 "$digest"
"$app" dataset verify "$digest" --config reader.toml
"$app" serve --config reader.toml --demo >service.log 2>&1 &
server=$!
for attempt in {1..20}; do
    sleep 0.25
    kill -0 "$server"
    if "$app" health >/dev/null 2>&1; then break; fi
done
"$app" health
```

Expect `"active":true` and `"records":41`. Open the [local address finder](http://127.0.0.1:8786/) and enter `2500`. Select **Biel Bienne** and **École Straße**.

## 3. Check three outcomes

```bash
"$app" edition
"$app" search --postcode 2500
for house in 10 2A 9; do
    "$app" validate --postcode 2500 --locality 'Biel Bienne' \
        --street 'École Straße' --house "$house"
done
```

| House | Expected result | Meaning |
| --- | --- | --- |
| 10 | `multiple` | Two entrances match. Ask the user to choose. |
| 2A | `unique` | One entrance matches. |
| 9 | `none` | No entrance matches this edition. |

If the listener fails, check `service.log` and [diagnose readiness](troubleshooting.md). While the service runs you can also [try the HTTP API](../api.md).

## 4. Finish

Stop your test process in the original shell with `kill -TERM "$server"`. The directory printed by `printf '%s\n' "$state"` still contains your test database and log.

For real data, start with a **new** [SQLite directory](portable.md#start-with-sqlite) or [persistent NixOS service](sqlite.md). Use only an authorized original Swiss Post delivery there.
