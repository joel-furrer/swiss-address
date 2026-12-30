# HTTP API v1

Use GET with URL-encoded query parameters. Responses are UTF-8 JSON. The default base URL is `http://127.0.0.1:8786/api/v1`. Download the [OpenAPI 3.1 specification](openapi.json) for schemas and field constraints.

## Validate an address with curl

Use Bash, curl and jq against the [synthetic directory](guide/try.md). For your own service, change `api` and use an address from its published edition. Send requests only to a trusted endpoint. Addresses appear in URLs, so disable query-string logging on proxies.

```bash
(
    set -euo pipefail
    api=http://127.0.0.1:8786/api/v1
    curl -fsS "$api/ready" | jq -e '.ready and .published'
    version=$(curl -fsS "$api/edition" | jq -er '.id')
    curl -fsSG "$api/validate" \
        --data-urlencode "version=$version" \
        --data-urlencode 'postcode=2500' \
        --data-urlencode 'locality=Biel Bienne' \
        --data-urlencode 'street=École Straße' \
        --data-urlencode 'house=10' |
        jq '{outcome, truncated, ids: [.addresses[].id]}'
)
```

The synthetic service returns `true` followed by a `multiple` result. Change `10` to `2A` for a unique match or `9` for no match. A failed readiness check stops the example before validation.

| Outcome | Client action |
| --- | --- |
| `unique` | Use the canonical address and keep its entrance ID with the edition. |
| `multiple` | Ask the user to choose an entrance. If `truncated` is true, offer a narrower [guided selection](#guided-selection). |
| `none` | Offer a correction. A network or HTTP error gives no answer about address validity. |

## Service metadata and text clients

Paths below are relative to the API base. Add `version` to directory requests to pin the archive SHA-256 returned as `id` by `/edition`. Preserve identifiers as strings, including any leading zeroes.

| Route | Query | Result |
| --- | --- | --- |
| `/live` | None | Process liveness, independent of storage. |
| `/ready` | None | Database name, `ready` and `published`. A migrated but empty database can be ready. |
| `/edition` | Optional `version` | Digest, effective date, edition code and total source records. |
| `/search` | `postcode` or `locality`, optional `street` and `house` | Up to 20 address candidates. |
| `/validate` | `postcode`, `locality`, `street`, optional `house` | Exact match outcome. An empty house matches an entrance with no designation. |
| `/autocomplete` | `kind=locality` and `prefix`, or `kind=street`, full `postcode` and `prefix` | Up to 12 text suggestions. |

For a standalone search of the current edition, run

```bash
curl -fsSG http://127.0.0.1:8786/api/v1/search \
    --data-urlencode 'postcode=2500'
```

Text search and validation return `edition`, `outcome`, `truncated` and `addresses`. Send a four-digit postcode with no leading zero. The server rejects control characters and limits locality to 80 characters, street and prefix to 100 each, and house to 24.

## Guided selection

Start with `/localities` and keep `edition.id` from its response. Pass it as `version` on every dependent request. The effective date alone cannot distinguish two deliveries on the same day. Never mix parent IDs with text-search fields.

| Route | Send | Use the result |
| --- | --- | --- |
| `/localities` | Required `prefix`, optional `version` | Choose a postal locality (ONRP). Results include `id`, `postcode`, `locality`, `canton`, `supplement` and `matched_name`. Check `auto_select`. |
| `/streets` | `version`, `locality_id`, optional `prefix` | Choose a street (STRID) by `id`, `street` and `matched_name`. An empty prefix browses the locality. |
| `/houses` | `version`, `locality_id`, `street_id`, optional `prefix` | Choose an entrance (HAUSKEY) by `id` and `house`. Use `unnumbered=true` with an empty prefix for buildings without a number or suffix. |
| `/selection` | `version`, `locality_id`, `street_id`, `house_id` | Recheck the entire chain. Expect `unique` with the canonical address or `none` if the relationship is absent. |
| `/search` | `version`, `locality_id`, optional `street_id` | Browse up to 20 addresses under the selected parent. |

The first three routes return `edition`, `suggestions` and `truncated`. Each page has up to 12 options. The service checks one extra row for more matches. The final two routes return the same structure as text search. See the [JavaScript selection example](../examples/cascade.mjs).

## Matching rules

**Postcodes.** Enter one to four ASCII digits. Only a complete postcode with one eligible result permits automatic selection. Text and approximate matches always require a choice. A locality needs a street with a building. A street needs a building. The service checks eligibility before limiting results.

**Names.** Locality lookup matches case-insensitive literal prefixes on official names and type-2 aliases. Exact names rank first. The development backends treat `ß`, `ẞ` and `ss` as equivalent in name matching and return the original spelling. Street lookup includes official, reordered and alternative names within the chosen locality. The response distinguishes the canonical label from the matched label. Exact validation follows the Swiss Post rules for addressable aliases.

**Spelling.** When ordinary lookup finds nothing, a locality name of 4–28 characters can match a canonical name by one insertion, deletion or substitution. The service checks up to 128 eligible names with the same first two letters and a length difference of at most one. This fallback can miss matches.

**House numbers.** The service combines the source number (HNR) and suffix (HNRA), then sorts by numeric base, suffix and building ID. Empty numeric bases sort last. A suffix alone differs from a missing designation. The unnumbered filter works independently of sort order.

For example, the October 2026 edition had 4,072 eligible postal localities out of 5,044 records. Office-only records remained in the data. `8406` selected Winterthur, while `8135` offered three combinations. Both `Winterthur` and `Wintertur` found six eligible codes, 8400, 8404, 8405, 8406, 8408 and 8409. Results depend on the edition.

## Editions and failures

An unpinned request uses the active edition. The reader resolves the edition and its rows in one transaction. Inactive editions are unavailable by default. The operator can enable [historical reads](product.md#server-configuration) for retained editions.

| HTTP status | What to do |
| --- | --- |
| 200 | Inspect the result, including empty lists, ambiguous addresses and `published: false`. |
| 400 | Correct invalid parameters or an incomplete selection. |
| 404 | If the pin is unknown or unavailable, fetch the current edition and restart selection. Discard the old IDs. |
| 500 | Report an internal result or identity check failure to the operator. |
| 503 | Check readiness. Bound retries and keep the same edition pin while available. |

API handler errors include an `error` string. Framework errors for unknown routes and methods can differ. By default the service allows 32 connections and eight concurrent directory requests. At the 30-second HTTP deadline it can close the socket without a JSON response. [Service limits](product.md#server-configuration)

### Search during publication

On Db2, searches can return **HTTP 503 during publication**. Never interpret this as a missing address or retry a write because a read timed out.

The verifier compares fields before calling the publication procedure. The procedure locks the publication row exclusively during directory checks and writes to the audit, selection and history. Readers need shared locks. A timed-out request can occupy a worker until cancellation.

Schedule large imports in low-traffic periods. Measure statement and end-to-end durations separately. If your latency budget permits longer waits, test `query_seconds` (default 12) and `request_seconds` (default 30) together with proxy and client deadlines. Monitor saturation, readiness and 503 counts. Reconcile interrupted activation against a fresh catalogue and generation.

One cutover returned 252 successful searches out of 254. Two requests failed after 12.0 and 13.1 seconds with a 12-second statement timeout. A [separate Db2 rehearsal](reviews/portable-results.md#full-delivery-on-db2) observed the reader waiting on the publication lock. Measure at your site before committing to availability targets. [Qualification limits](reviews/rc1-results.md#release-and-site-decisions)

## Integration examples

From a source checkout with Python 3, run the [validation client](../examples/validate.py) against the local synthetic service. Expect a JSON result and a prompt to choose an entrance on stderr.

```bash
python3 examples/validate.py 2500 'Biel Bienne' 'École Straße' 10
```

For a typed client, [run the Rust example](product.md#native-rust-integration). For a guided browser flow, the [JavaScript module](../examples/cascade.mjs) awaits a choice function at each step.

To check responses against OpenAPI, run the verifier from the checkout with Nix flakes. It takes the service origin **without** `/api/v1`. Choose a prefix present in your edition.

```bash
nix run .#verify-api -- http://127.0.0.1:8786 --prefix 2500
```

For a deliberately disconnected test service, use `--disconnected` instead of `--prefix 2500` to check liveness, invalid input and database failure responses.

## Db2 plans and timings

See [measured plans, timings and reproduction steps](acceptance.md#db2-plans-and-timings).
