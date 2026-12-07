# Guided directory API

The browser selects a postal locality (ONRP), a street (STRID) and a building or entrance (HAUSKEY). Identifiers are decimal strings. A selection consists of its identifiers and its published archive SHA-256. The digest distinguishes editions, including two deliveries with the same effective date. Every dependent request supplies this digest as `version`.

| GET route | Query | Result |
| --- | --- | --- |
| `/api/v1/localities` | Required literal `prefix` and optional `version` | `suggestions` of `{id,postcode,locality,canton,supplement,matched_name}`, plus `auto_select`. |
| `/api/v1/streets` | `version`, `locality_id`, optional `prefix` | `suggestions` of `{id,street,matched_name}`. Empty prefix browses the selected locality. |
| `/api/v1/houses` | `version`, `locality_id`, `street_id`, optional `prefix` | `suggestions` of `{id,house}`. `unnumbered=true` with empty prefix selects buildings with both source house fields absent. |
| `/api/v1/search` | `version`, `locality_id`, optional `street_id` | Up to 20 addresses inside the selected parent. The original text-search parameters are also supported in a separate request. |
| `/api/v1/selection` | `version`, `locality_id`, `street_id`, `house_id` | Rechecks the entire chain in Db2. Returns the canonical address with `outcome: "unique"` or an empty list with `outcome: "none"`. |

All suggestion responses carry `edition`, `suggestions` and `truncated`. Results are limited to 12 options. An extra fetched row detects additional matches. `/selection` and `/search` use the existing `{edition,outcome,truncated,addresses}` structure. The original text-validation endpoint continues to distinguish multiple building identities at the same apparent address. Malformed parameters return HTTP 400, an unknown edition returns 404 and a missing parent-child relationship yields an empty result. Service saturation and database failures return 503. The read-only connection pool admits eight concurrent requests, with a 12-second statement timeout.

## Matching rules

An eligible locality has a real street with a building in the selected edition. A street suggestion must have at least one building. Eligibility is checked before limiting results. The October 2026 edition contains 4,072 eligible postal localities among 5,044 source locality records. Source office-only records remain available in the published data.

One to four ASCII digits match the public postcode prefix. Exactly one eligible result for a complete four-digit postcode allows automatic selection. Text and approximate suggestions always require a choice. `8406` selects Winterthur, while `8135` offers three different combinations. Searching for Winterthur returns six eligible codes, 8400, 8404, 8405, 8406, 8408 and 8409.

Text matching uses case-insensitive literal prefixes on official locality names and type-2 locality aliases. Exact names rank before longer matches. The response includes the canonical label and the matching label. If ordinary locality lookup finds nothing, qualifying inputs of 4–28 characters can match a canonical name by a single insertion, deletion or substitution. This fallback checks up to 128 eligible names sharing the first two letters and differing in length by at most one character. It is deliberately incomplete. `Wintertur` finds the six Winterthur combinations. Street lookup includes source-provided official, reordered and alternative names under the selected locality. An alternative label helps locate the canonical street. Exact text validation retains the Swiss Post rules for addressable aliases.

House options come directly from the edition. The query joins the selected street and locality, concatenates the supplied HNR and HNRA, then sorts by numeric base, suffix and building ID. Empty numeric bases sort last. The explicit unnumbered filter works independently of that order. A suffix-only designation is distinct from a missing designation. In the original edition 6,076 buildings have neither house component, at most one per street. In the historical synthetic edition, two buildings have the same designation 7b and different HAUSKEYs. Each can be selected and validated separately.

## Db2 plans and timings

IBM `db2expln` compiled seven parameterized suggestion and validation shapes on CHADDR and CHADDRT under Db2 12.1.5.0. Both used existing edition and source identity indexes. Locality matching reads edition-scoped locality/alias rows and uses a correlated first-street and first-building eligibility probe through I04_LOOKUP and I06_LOOKUP. Named streets also use I05_LOOKUP for aliases. Houses use the street key and I06_LOOKUP. Final validation probes the locality, street and building keys.

The first production rollout exposed a difference hidden by CHADDRT’s synthetic attempts. With one edition in CHADDR, the optimizer converted the original nested existence predicates to a hash join scanning R06. The package monitor recorded 21,172,698 rows read for 11 postcode-prefix executions. Legacy text lookup read 9,174,190 rows across five executions. Production had accurate table and index cardinalities. Adding `OPTIMIZE FOR 1 ROW` or substituting a postcode range retained the full scan in the explain plan.

The first-row membership probes eliminated the R06 scan. On three isolated requests per route, Db2 connection counters for the read-only candidate process increased by 21 rows for postcode-prefix `8406` (7 per call) and by 7,290 rows for legacy postcode `8001` (2,430 per call). These counters include the edition lookup. Legacy text lookup now filters houses **within** each candidate street before retaining its first 21 buildings by source key. Every street is contiguous in the final sort, so this preserves the original global 21-row result. Postcode-only search's estimated Db2 cost changed from 43,386 to 235. The release uses the existing indexes and grants. Side-by-side requests on CHADDR returned identical payloads for postcode and name prefixes, spelling, legacy text search, both original autocomplete modes and exact positive/negative validations. The original guide-derived alias, blank designation and suffix-only cases passed. A CHADDRT regression verifies that a house after the 21st position remains searchable and validatable.

These HTTP measurements used the same service binary, loopback on Rocky, 32 warm requests per scenario and four workers. Both databases published the same 4,094,306-record edition. The CHADDR session used its read-only service identity. The spelling scenario includes the initial lookup that found no match.

| Request | CHADDRT median (ms) | CHADDRT p95 (ms) | CHADDR median (ms) | CHADDR p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Postcode prefix | 2.2 | 16.2 | 4.2 | 17.5 |
| Locality name | 16.9 | 32.5 | 11.0 | 22.3 |
| Locality spelling suggestion | 28.7 | 30.8 | 14.7 | 23.1 |
| Street browse | 3.1 | 7.4 | 3.8 | 9.1 |
| Street prefix | 52.9 | 65.5 | 3.9 | 8.8 |
| House prefix | 2.6 | 19.5 | 2.8 | 9.9 |
| Scoped address browse | 2.7 | 9.5 | 3.7 | 14.2 |
| Selected address validation | 2.2 | 7.8 | 3.1 | 8.2 |

The production postcode-only legacy search measured 15.6 ms median and 32.3 ms p95. Exact legacy validation measured 5.3 ms median and 26.3 ms p95. First requests on a fresh CHADDR service process took 37 ms for `8406` and 97 ms for postcode-only `8001`. Immediate repeats took 18 ms and 12 ms. Earlier queries against the deployed release took 0.6–1.1 seconds each on the same database. Db2's shared caches stayed active throughout.

Run the acceptance on a CHADDRT service through its SSH tunnel. `--history` additionally exercises the retained synthetic ambiguous edition. `--blank-case ONRP STRID HAUSKEY` verifies a separately selected building without a designation. The SQL for finding a real example as the project reader is shown below.

```bash
python3 -B acceptance/cascade_api.py http://127.0.0.1:19787 --history --timings
```

```sql
SELECT s.K_ONRP, s.K_STRID, b.K_HAUSKEY
FROM CHADDR.V04 s JOIN CHADDR.V06 b ON s.K_STRID=b.K_STRID
WHERE b.HNR IS NULL AND b.HNRA IS NULL FETCH FIRST 1 ROW ONLY
```

To reproduce an access plan, the project operator can run the IBM explain utility from a writable project scratch directory on the VM with the Db2 instance profile loaded, against CHADDRT. Set `checkout` to the path of the reviewed project files. For example:

```bash
db2expln -database CHADDRT -statement "$(tr '\n' ' ' < "$checkout/service/src/cascade/houses.sql")" -terminal -graph
```

## Service metadata and text clients

| GET route | Request | Successful response |
| --- | --- | --- |
| `/api/v1/ready` | No parameters | Reader identity verified, database name, `ready` and `published`. |
| `/api/v1/edition` | Optional published `version` | Archive digest in `id`, effective date, edition code, total source records. |
| `/api/v1/autocomplete` | `kind=locality` and `prefix`, or `kind=street`, full `postcode` and `prefix` | Up to 12 text suggestions. The guided UI uses the parent-ID routes above. |
| `/api/v1/search` | `postcode` or `locality`, optional `street` and `house` | Bounded canonical address candidates. |
| `/api/v1/validate` | `postcode`, `locality`, `street`, optional `house` | `outcome` is `none`, `unique` or `multiple`. Empty house matches a building with no designation. |

A text client can repeat a validation on an explicitly selected edition. This worked against the published **synthetic historical CHADDRT fixture**. The response projection contains its two invented building IDs.

```bash
base=http://127.0.0.1:19787/api/v1
fixture=a7680167e510b4f430dafb690b941fc2494ad2312276d1ba86dda32068e2a0f4
curl -fsSG "$base/houses" --data-urlencode "version=$fixture" \
    --data-urlencode locality_id=11 --data-urlencode street_id=31 | jq .suggestions
```

```json
[{"house":"7b","id":"51"},{"house":"7b","id":"52"}]
```

The request `GET /api/v1/selection` without its parent identifiers returns HTTP 400 and `{"error":"Select a postal locality and supply its edition."}`. A valid but unmatched chain produces HTTP 200 and an empty `addresses` array. The latter response lets the UI distinguish an address lookup from an operational failure.

## Product service

The complete machine-readable [OpenAPI 3.1 contract](openapi.json) includes the database-independent GET /api/v1/live endpoint. The default product configuration returns HTTP 404 when a version pin belongs to a retained inactive edition. Refresh the edition and restart dependent selections in that case. The historical examples above apply to the reference deployment with historical_reads enabled. An unpinned request always resolves the active edition. The current service and examples use UTF-8 JSON and URL-encoded query parameters.

Use the [Python example](../examples/validate.py) to distinguish a validation result from an HTTP failure. The [JavaScript example](../examples/cascade.mjs) calls the public selection endpoints and accepts an asynchronous user-choice function at each step. The CLI and example tests use synthetic rows with two building IDs sharing one designation.

To verify the contract on a running, published directory, run `nix run .#verify-api -- http://127.0.0.1:8786 --prefix 8406`. Choose a prefix present in your edition. This read-only test resolves actual locality, street and entrance IDs and validates each response against its OpenAPI schema. For a test server with an intentionally missing DSN, pass `--disconnected` to check liveness, invalid input and database failure responses.
