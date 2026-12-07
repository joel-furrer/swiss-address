# Swiss Post sorting directory

The supplied edition supports a locality → street or named location → building entrance lookup. Street names, postal codes and even postal-code/name pairs can repeat. Retain the source identifiers for joins and return ambiguity to the caller when appropriate. The [edition profile](edition-20261017.md) contains the complete field dictionary in wire order, measured field counts, key tests and link checks for REQ-0001–0003 and REQ-0006–0007.

## Inputs and reproduction

The local 27,985,896-byte archive is `data/raw/Post_Adressdaten-20261006.zip`. Its date token matches its sole member's filename. The authoritative effective date and random edition code come from the type 00 header. A filename date alone cannot establish which edition is valid on a given day.

Post CH AG's German *Strassenverzeichnisse – Detailinformationen und Datenstrukturen*, August 2024, describes the format. The local copy at `docs/upstream/DE_Anleitung_Strassenverzeichnisse.pdf` is 484,690 bytes, SHA-256 `3ff273529eb0968738dd8609a7ef8b5f1839c56ba8570f3fc7adf0edec0bc931`. Page 4 gives the encoding and delimiter, p. 7 distinguishes product variants, pp. 8–16 define fields, p. 18 describes sorting sentinels, p. 21 describes distribution, and p. 22 lists territorial codes. The guide identifies the Swiss Post customer centre as the distribution channel. The supplied files contain no authenticated download history, acquisition account, original URL or redistribution grant. The guide describes the sorting product as free to obtain through an account. Reuse or publication of the archive, excerpts of actual addresses, or the PDF requires separate rights evidence. The repository contains derived measurements and invented test inputs.

From the repository root, use Python 3.11 or later with its standard SQLite and ZIP modules. The offline profiler opens the archive read-only, streams the member without extraction, checks CRC on reaching EOF and writes indexes only in a private temporary directory. Its research limits are 64 MiB compressed archive, 512 MiB member, and 4 KiB per physical line. The main SQLite index file has a 262,144-page cap. Reserve temporary disk space for sorting and joins. SQLite here is a scratch analysis tool. The [Db2 verification procedure](../../db/README.md) exercises the production schema and transaction rules separately.

```sh
python3 -B research/discovery/test_profile.py -v
python3 -B research/discovery/profile.py data/raw/Post_Adressdaten-20261006.zip > /tmp/swiss-address-edition.md
diff -u docs/data/edition-20261017.md /tmp/swiss-address-edition.md
sha256sum data/raw/Post_Adressdaten-20261006.zip docs/upstream/DE_Anleitung_Strassenverzeichnisse.pdf
```

Independent Info-ZIP decompression, SHA-256 and a byte-level field count reproduced the member digest, all nine row counts and all nine type/arity combinations. Both source file hashes remained unchanged after analysis.

The fixture in `research/discovery/fixtures/sorting.utf8` uses invented names and IDs. Tests encode it as Windows-1252 with CRLF and build a fresh ZIP. Tests also exercise a different record order, repeated keys, missing parents, code/width/date errors, archive CRC failure, invalid encoding and ambiguous or unsafe paths. A structural error aborts the profile. Field and link discrepancies appear as counts, which allows complete analysis of a structurally readable edition.

## Wire format and edition scope

Page 7 lists eight base record kinds, 00 through 07 including the edition header. The sorting product adds 08 NEW_BOT_B. Its nine observed kinds therefore agree with the guide. Page 4 specifies Windows-1252 and semicolons for this product. The guide supplies no line-ending rule. CRLF is the verified edition profile; other framing needs a separately evidenced profile.

The CSV is a tagged union. Each line begins with a two-character record type. There is no column-name row. Windows-1252 strict decoding, semicolon splitting without trimming, and preserving trailing empties produced the documented arity on every row. All physical lines ended in CRLF. The two double quote bytes occurred inside one alternative building name. The supplied data does not establish an escaping convention for an embedded semicolon or a newline in a name. Diagnose unexpected arity or framing before applying field semantics.

The guide also describes georeferences (10), optional household statistics (11) and building/municipality assignments (12). None occurred here. The geographic product uses UTF-8 and has different licensing. A join from a building to its street and postal locality yields the locality's municipality. Type 12 would be the separate source for a building-level political municipality assignment.

### Fields documented only for other products

Guide pp. 16–17 give the following wire order. Every row starts with required `REC_ART VARCHAR(2)` and required `HAUSKEY NUMBER(13)` referencing a building. The local archive has zero rows of all three kinds, so lexical representation, key uniqueness and referential integrity for these products remain untested.

| Type | Remaining fields in guide order |
| --- | --- |
| 10 NEW_GEO | Required `RECHTS_KOORD`, `HOCH_KOORD`, `HOEHE_KOORD` are decimal (9,1) easting, northing and height. Required `GBDE_STATUS VARCHAR(1)` describes coordinate status. Required `STR_GEOPOST_ID NUMBER(13)` and `ADR_GEOPOST_ID NUMBER(38)` identify street and address. Optional `LAGE_BEZ VARCHAR(60)` describes a building without a house number. |
| 11 NEW_HH | All six remaining fields are optional. `HH_TOTAL`, `HH_ZUSTELL` and `HH_STOP` are household counts of width 5. The guide labels the single-family-house indicator `HH_EFH` as NUMBER(1) but describes Y/N values. `ANZ_NAT_PERS` and `ANZ_FIRMEN` are person and legal-entity counts of width 5. Obtain an actual licensed delivery before choosing the indicator type. |
| 12 NEW_GEB_COM | Both remaining fields are required. `BFSNR NUMBER(10)` references a municipality and `GILT_AB NUMBER(8)` gives the effective date of the assignment. |

## Inspector review against the guide

The reader checks one leading header, field counts and widths, required values, numeric form and dates, typed identities, the six-digit delivery-office code and the documented official/PO-box flags. The archive path reads a capped snapshot and streams the member without extracting it. The compressed budget is 64 MiB, expanded budget 512 MiB, directory budget 4 KiB and record budget 4 KiB including CRLF. Declared offsets and lengths are checked before slicing. The decompressor must reach its final block at the declared boundary and match byte count and CRC. The member and archive digests cover the actual bytes read. For an uncompressed stream, `inspect` limits each record; its total input can continue until EOF. Library errors retain their cause, including the record number or field for row failures.

The deployed publisher checks unique source keys, required parent links and resolution of required routing postcode references. Width-valid classifications such as postal type, language, street location, street alias type and building designation use edition-level checks to reject unknown values. The guide and prior editions alone cannot establish the meaning of a new code. The executable policy is in [migration 003](../../db/migrations/003_source_validation.sql). The release policy for visible addresses is in [ADR 0001](../adr/0001-import-and-publication.md).

## Relationship model

| Entity | Identity and relationships within one edition |
| --- | --- |
| 00 Edition | One observed header scopes every row. Preserve effective date, edition code, archive digest and source together. |
| 01 Postal locality | ONRP is the publisher's stable identifier. BFSNR resolves to 03. The composite of POSTLEITZAHL and two-character PLZ_ZZ distinguishes entries. A delivery-office ONRP points back to 01. |
| 02 Locality alias | The guide assigns LAUFNUMMER within ONRP. This pair was unique. Multiple aliases may belong to one locality. |
| 03 Municipality | BFSNR identifies the municipality. AGGLONR is a potential self-reference with observed zero and unresolved nonzero values. |
| 04 Street or named location | STRID identifies a designation under one 01.ONRP. A PO box office may refer back to 01. |
| 05 Street alias | STRID_ALT identifies a designation belonging to one 04.STRID. Type distinguishes alternate, translated and historical designations. Guide pp. 13–14 restrict their use in postal addressing. |
| 06 Address or entrance | HAUSKEY identifies an entrance under one 04.STRID. Both house-number parts are optional. A present PO box office refers to 01. |
| 07 Building alias | HAUSKEY_ALT identifies a designation belonging to one 06.HAUSKEY. |
| 08 Delivery sorting | HAUSKEY references 06. Each observed building has zero or one sorting record. The guide specifies a reference and describes sorting data. Uniqueness was tested on this edition. |

## Edition-specific validation decisions

- No documented primary key was duplicated. All mandatory fields were nonempty. Width, numeric-form and calendar-date checks passed. Comparisons of numeric identifier fields disregard padding. Preserve lexical codes, including postal supplements, when displaying or deriving sorting codes.
- There are 840 postal codes with multiple postal-locality records. Despite the guide's uniqueness description, the combination with official short name still yields two excess rows and the combination with official long name yields one. Never choose one matching locality based solely on a shared postcode/name.
- All 1,993 locality alias references resolve. The guide explicitly permits designation type 2 in addressing. The edition has 574 type 2 aliases and 1,419 type 3 aliases. Preserve the latter and withhold a postal-validity decision based on those aliases pending a definition. Both 01 and 03 also contain one territorial code `IT` outside the guide's appendix. Retain it as supplied.
- AGGLONR is zero in 1,040 municipality rows. Among the other rows, 62 refer to 32 values absent from this edition's municipality keys. A hard foreign key for this field would reject supplied data. Classify zero separately and report unresolved references without synthesizing parent municipalities.
- Every routing record resolves to a building. One building has no routing record. Thirty-two routing rows have an addressing postal code absent from the locality composite and different from the code reached through building → street → locality. Report these rows and retain the supplied routing values. All 32 have both sorting postal codes numerically zero. The guide documents the zero delivery-district code (p. 18). It gives no corresponding APLZ rule.
- The delivery office postal code agrees with the ONRP lookup in every locality record. Empty PO box reference fields and zero sentinels require field-specific treatment. All reload-depot fields are empty in this edition, consistent with their optional status. There are 385 buildings with a suffix and no numeric house number and 6,076 with both parts empty.

The importer should surface these categories by edition and location. Decisions about publishing an import with documented exceptions belong in its validation policy. These measurements provide no guarantees about future editions.


## Routing and addressing postcodes

Swiss Post defines the address locality in NEW_PLZ1. NEW_STR.ONRP links the street to that locality, and NEW_GEB.STRID links its building to the street. The routing record NEW_BOT_B links to the building by HAUSKEY. Its APLZ is an addressing postcode carried by that routing record. BBZ-PLZ is the separate delivery-district or PO-box office postcode. Section 3.1 obtains the first six digits of the sorting key from the locality’s POSTLEITZAHL and PLZ_ZZ. Sections 2.3.2, 2.3.5, 2.3.7 and 2.3.9 define these fields. We found no requirement that NEW_BOT_B.APLZ equal the street locality’s composite postcode. [Swiss Post format guide, pp. 8–18](https://www.post.ch/-/media/post/kundenadressen-pflegen/dokumente/anleitung-strassenverzeichnisse.pdf)

SwissAddress preserves all original fields. A nonzero routing APLZ may identify a different six-digit postal locality in the same edition. The importer records one ROUTE_APLZ_DIFFERENT observation for each such mismatch. It rejects an unresolved APLZ or nonzero BBZ-PLZ and a missing building, street or locality. The previously observed pair of zero sorting codes remains a separate ROUTE_CODES_ZERO observation. The guide documents the zero BBZ-PLZ behavior. The paired-zero treatment is an observed compatibility policy. Neither count limits publication. The API uses the building → street → addressing locality relationship for search, suggestions and validation.

The writer’s private import report and validation.txt receipt include route_aplz_different. CHADDR.AUDIT retains the count for each edition. An authorized operator can bound an investigation by attempt and page through CHADDR.ROUTE_POSTCODE_DIFFERENCE ordered by RECORD_NO. This view contains source record numbers, building keys, APLZ, BBZ_PLZ and LOCALITY_POSTAL6. Filter on nonzero codes to exclude paired-zero observations. Keep individual source values in the licensed environment.
