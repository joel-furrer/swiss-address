# Changelog

## Unreleased

- Package the read-only API, archive utilities and public CLI for x86_64-linux with a NixOS module.
- Configure the listener, pool, DSN, reader credential and optional demo through validated service settings.
- Query address search, validation, readiness and the active edition through the public CLI.
- Default service queries to the active edition and reject stale pins. The reference school deployment explicitly enables its previous historical browsing behavior.
- Schema 005 records import build information, guards edition chronology, supports explicit rollback and protects the selected and previous editions during resumable cleanup.
- License SwissAddress project code under MIT. Supply the Swiss Post archive and the licensed IBM runtime separately.
- Schema 006 preserves resolved route/locality postcode differences, reports them per edition and rejects unresolved required postcodes. All address queries continue to use the street locality.
