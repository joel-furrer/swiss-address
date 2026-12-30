-- Withhold archive filenames and importer metadata from the HTTP identity.
-- Mismatches between the source header and catalogue fail closed.
CREATE VIEW directory_index AS
SELECT e.attempt_id,e.archive_sha256,e.effective_date,e.edition_code,e.expected_rows
FROM available_editions e JOIN r00 h ON h.attempt_id=e.attempt_id
WHERE e.effective_date=h.vdat AND e.edition_code=h.zcode;
