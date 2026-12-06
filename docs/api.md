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

IBM `db2expln` compiled the service SQL with parameter markers on CHADDRT under Db2 12.1.5.0. The postcode plan uses the edition/postcode/supplement key, then indexed street and building probes to establish eligibility. Locality name and spelling lookups read edition-scoped locality rows. Alias matching ranks multiple names within each ONRP. Street browse and named lookup use I04_LOOKUP for the selected locality and I06_LOOKUP for building existence. Named lookup also probes I05_LOOKUP for aliases. House lookup uses the scoped street key and I06_LOOKUP. Exact validation probes the existing locality, street and building keys. These plans and the full-edition timings supported retaining the indexes installed by migration 001.

On the Rocky VM, an HTTP client connected to the CHADDRT service over loopback. Each scenario used 32 warm requests across four workers against the 4,094,306-row published edition. Times are milliseconds. The spelling scenario includes the ordinary lookup before the fallback.

| Request | Median | p95 |
| --- | ---: | ---: |
| Postcode prefix | 13.5 | 46.3 |
| Locality name | 31.5 | 54.8 |
| Locality spelling suggestion | 281.0 | 463.7 |
| Street browse | 5.8 | 27.9 |
| Street prefix | 87.8 | 119.1 |
| House prefix | 3.3 | 10.2 |
| Scoped address browse | 4.6 | 16.4 |
| Selected address validation | 3.4 | 8.5 |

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
db2expln -database CHADDRT -statement "$(cat "$checkout/service/src/cascade/houses.sql")" -terminal -graph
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
