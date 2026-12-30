# HTTP API v1

Use HTTP GET with URL-encoded query parameters. The default API base is `http://127.0.0.1:8786/api/v1`. Successful requests return UTF-8 JSON. For exact field names, types, required parameters and response shapes, use the [OpenAPI 3.1 contract](openapi.json).

## Service metadata and text clients

| GET route | Request | Successful response |
| --- | --- | --- |
| `/api/v1/live` | No parameters | Process liveness, independent of Db2. |
| `/api/v1/ready` | No parameters | Reader identity verified, database name, `ready` and `published`. |
| `/api/v1/edition` | Optional published `version` | Archive digest in `id`, effective date, edition code, total source records. |
| `/api/v1/autocomplete` | `kind=locality` and `prefix`, or `kind=street`, full `postcode` and `prefix` | Up to 12 text suggestions. The guided UI uses the parent-ID routes under Guided selection. |
| `/api/v1/search` | `postcode` or `locality`, optional `street` and `house` | Bounded canonical address candidates. |
| `/api/v1/validate` | `postcode`, `locality`, `street`, optional `house` | `outcome` is `none`, `unique` or `multiple`. Empty house matches a building with no designation. |

Use `curl -fsSG http://127.0.0.1:8786/api/v1/search --data-urlencode postcode=8406` against a published directory. Search returns up to 20 candidates. For an exact validation, inspect `outcome`. Several distinct entrances can share a written address. Present the candidates to the caller and retain the selected entrance ID.

## Guided selection

The browser selects a postal locality (ONRP), a street (STRID) and a building or entrance (HAUSKEY). Identifiers are decimal strings. A selection consists of its identifiers and its published archive SHA-256. The digest distinguishes editions, including two deliveries with the same effective date. Every dependent request supplies this digest as `version`.

| GET route | Query | Result |
| --- | --- | --- |
| `/api/v1/localities` | Required literal `prefix` and optional `version` | `suggestions` of `{id,postcode,locality,canton,supplement,matched_name}`, plus `auto_select`. |
| `/api/v1/streets` | `version`, `locality_id`, optional `prefix` | `suggestions` of `{id,street,matched_name}`. Empty prefix browses the selected locality. |
| `/api/v1/houses` | `version`, `locality_id`, `street_id`, optional `prefix` | `suggestions` of `{id,house}`. `unnumbered=true` with empty prefix selects buildings with both source house fields absent. |
| `/api/v1/search` | `version`, `locality_id`, optional `street_id` | Up to 20 addresses inside the selected parent. The original text-search parameters are also supported in a separate request. |
| `/api/v1/selection` | `version`, `locality_id`, `street_id`, `house_id` | Rechecks the entire chain in Db2. Returns the canonical address with `outcome: "unique"` or an empty list with `outcome: "none"`. |

Guided suggestion responses carry `edition`, `suggestions` and `truncated`. Results are limited to 12 options. An extra fetched row detects additional matches. `/selection` and `/search` use the existing `{edition,outcome,truncated,addresses}` structure. The original text-validation endpoint continues to distinguish multiple building identities at the same apparent address. Malformed parameters return HTTP 400, an unknown edition returns 404 and a missing parent-child relationship yields an empty result. Service saturation and database failures return 503. By default the read-only pool admits eight concurrent requests with a 12-second statement timeout.

## Matching rules

An eligible locality has a real street with a building in the selected edition. A street suggestion must have at least one building. Eligibility is checked before limiting results. The October 2026 edition contains 4,072 eligible postal localities among 5,044 source locality records. Source office-only records remain available in the published data.

One to four ASCII digits match the public postcode prefix. Exactly one eligible result for a complete four-digit postcode allows automatic selection. Text and approximate suggestions always require a choice. `8406` selects Winterthur, while `8135` offers three different combinations. Searching for Winterthur returns six eligible codes, 8400, 8404, 8405, 8406, 8408 and 8409.

Text matching uses case-insensitive literal prefixes on official locality names and type-2 locality aliases. The development adapters treat `ß`, `ẞ` and `ss` as equivalent for name matching. They preserve the original spelling in results. Exact names rank before longer matches. The response includes the canonical label and the matching label. If ordinary locality lookup finds nothing, qualifying inputs of 4–28 characters can match a canonical name by a single insertion, deletion or substitution. This fallback checks up to 128 eligible names sharing the first two letters and differing in length by at most one character. It is deliberately incomplete. `Wintertur` finds the six Winterthur combinations. Street lookup includes source-provided official, reordered and alternative names under the selected locality. An alternative label helps locate the canonical street. Exact text validation retains the Swiss Post rules for addressable aliases.

House options come directly from the edition. The query joins the selected street and locality, concatenates the supplied HNR and HNRA, then sorts by numeric base, suffix and building ID. Empty numeric bases sort last. The explicit unnumbered filter works independently of that order. A suffix-only designation is distinct from a missing designation.

## Editions and failures

An unpinned request resolves the active edition. The server reads the edition and its rows in the same Db2 transaction. Carry the response’s edition digest through dependent requests. By default a retained inactive digest returns 404. Reload the active edition and restart the selection. An operator can enable `historical_reads` to serve previously published, retained editions.

| Response | Meaning for the caller |
| --- | --- |
| 200 | Read the result, including a valid empty list or ambiguous match. Readiness can report `published: false` before the first import. |
| 400 | Invalid query parameters or incomplete selection. Correct the request. |
| 404 | Unknown or unavailable requested edition. Recheck the pin. |
| 500 | Internal result or identity check failed. Report the failure to the service operator. |
| 503 | Directory unavailable or busy. Check readiness before retrying. |

API handler errors include an `error` string. Route and method errors are handled by the HTTP framework. The service defaults to 32 accepted connections and a 30-second HTTP deadline. A timed-out connection can close before a JSON response is sent. [Service limits](product.md#server-configuration)

### Search during publication

The reader resolves the edition and its rows in a single transaction. A search can return HTTP 503 while a new edition is being published. Treat it as a temporary service failure. Check readiness, then retry the read with the same edition pin if it is still available. A 404 on that pin in active-only mode means the client should obtain the current edition and restart its selection. An empty result is meaningful only after a successful response.

During one licensed delivery cutover, 252 of 254 sampled postcode searches succeeded. The two 503 responses arrived after 12.0 and 13.1 seconds with a 12-second statement timeout. In a [separate Db2 rehearsal](reviews/portable-results.md#full-delivery-on-db2), the reader waited on the verifier’s exclusive lock on the publication row. A site that needs continuous search availability should measure its own cutover window. [Qualification and availability decision](reviews/rc1-results.md#release-and-site-decisions)

On Db2 the verifier compares the source fields before calling the publication procedure. The procedure holds the publication row exclusively while validating the directory and writing the audit, selection and history. Readers retain shared locks to keep their results consistent. A timed-out read can occupy a worker until cancellation. Do not retry a write because a reader timed out.

Schedule large imports in a low-traffic window. Measure the statement and end-to-end durations separately. In the TOML configuration, `query_seconds` defaults to 12 and `request_seconds` to 30. If your latency budget permits longer waits, test both limits together with the proxy and client deadlines. Raising one limit can simply move the failure to another layer. Keep retries bounded and monitor saturation, readiness and HTTP 503 counts. Use a fresh catalogue and generation before re-planning an interrupted activation.

## Integration examples

The [Python example](../examples/validate.py) validates a supplied address and distinguishes ambiguity from transport failure. The [JavaScript module](../examples/cascade.mjs) accepts an asynchronous choice function for each step of a guided lookup. The [Rust client example](../crates/client/examples/validate.rs) decodes typed responses and handles all three outcomes. [Run the Rust example](product.md#native-rust-integration)

From a source checkout, run `nix run .#verify-api -- http://127.0.0.1:8786 --prefix 8406` against a published directory. Choose a prefix present in the edition. For a test service with an intentionally unavailable DSN, pass `--disconnected` to check liveness, invalid input and database failure responses.

## Db2 plans and timings

The [qualification record](acceptance.md#db2-plans-and-timings) preserves the measured Db2 plans, timings and reproduction procedure.
