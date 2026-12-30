-- Bind the archive identity and provenance to a second record at publication.
-- Protect against accidental catalogue changes, including a relabelled digest.
-- This is not an authentication mechanism against the database owner.
CREATE TABLE publication_receipts (
    attempt_id BIGINT NOT NULL PRIMARY KEY REFERENCES editions,
    archive_sha256 TEXT NOT NULL UNIQUE,
    archive_bytes BIGINT NOT NULL,
    source_name TEXT NOT NULL,
    member_name TEXT NOT NULL,
    member_bytes BIGINT NOT NULL,
    member_sha256 TEXT NOT NULL,
    effective_date TEXT NOT NULL,
    edition_code TEXT NOT NULL,
    expected_rows BIGINT NOT NULL,
    importer_version TEXT NOT NULL,
    imported_at TEXT NOT NULL,
    schema_version INTEGER NOT NULL REFERENCES directory_migrations CHECK (schema_version >= 3)
);

-- Retirement removes the source rows but preserves this identity permanently.
CREATE VIEW sealed_editions AS
SELECT e.*, p.schema_version
FROM editions e JOIN publication_receipts p ON p.attempt_id=e.attempt_id
WHERE p.archive_sha256=e.archive_sha256 AND p.archive_bytes=e.archive_bytes
  AND p.source_name=e.source_name AND p.member_name=e.member_name
  AND p.member_bytes=e.member_bytes AND p.member_sha256=e.member_sha256
  AND p.effective_date=e.effective_date AND p.edition_code=e.edition_code
  AND p.expected_rows=e.expected_rows AND p.importer_version=e.importer_version
  AND p.imported_at=e.imported_at;

-- As with initial installation, apply the PostgreSQL reader grants afterwards.
DROP VIEW directory_index;
CREATE VIEW directory_index AS
SELECT e.attempt_id,e.archive_sha256,e.effective_date,e.edition_code,e.expected_rows
FROM available_editions e JOIN r00 h ON h.attempt_id=e.attempt_id
JOIN sealed_editions p ON p.attempt_id=e.attempt_id
WHERE e.effective_date=h.vdat AND e.edition_code=h.zcode;
