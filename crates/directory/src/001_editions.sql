CREATE TABLE directory_migrations (
    version INTEGER NOT NULL PRIMARY KEY,
    sha256 TEXT NOT NULL CHECK (length(sha256)=64)
);
CREATE TABLE editions (
    attempt_id BIGINT NOT NULL PRIMARY KEY CHECK (attempt_id > 0),
    archive_sha256 TEXT NOT NULL UNIQUE CHECK (length(archive_sha256)=64),
    archive_bytes BIGINT NOT NULL CHECK (archive_bytes>0),
    source_name TEXT NOT NULL,
    member_name TEXT NOT NULL,
    member_bytes BIGINT NOT NULL CHECK (member_bytes>0),
    member_sha256 TEXT NOT NULL CHECK (length(member_sha256)=64),
    effective_date TEXT NOT NULL CHECK (length(effective_date)=8),
    edition_code TEXT NOT NULL,
    expected_rows BIGINT NOT NULL CHECK (expected_rows>0),
    importer_version TEXT NOT NULL,
    retired INTEGER NOT NULL DEFAULT 0 CHECK (retired IN (0,1)),
    imported_at TEXT NOT NULL DEFAULT (CAST(CURRENT_TIMESTAMP AS TEXT))
);
CREATE TABLE fingerprints (
    attempt_id BIGINT NOT NULL REFERENCES editions,
    family INTEGER NOT NULL CHECK (family BETWEEN 0 AND 8),
    records BIGINT NOT NULL CHECK (records>=0),
    sha256 TEXT NOT NULL CHECK (length(sha256)=64),
    PRIMARY KEY(attempt_id,family)
);
-- The most recent event is the publication pointer. There is no separate
-- mutable selection that could diverge from its history.
CREATE TABLE selections (
    generation BIGINT NOT NULL PRIMARY KEY CHECK (generation>0),
    attempt_id BIGINT NOT NULL REFERENCES editions,
    selected_at TEXT NOT NULL DEFAULT (CAST(CURRENT_TIMESTAMP AS TEXT))
);
CREATE INDEX selected_edition ON selections (attempt_id);
