CREATE VIEW available_editions AS
SELECT e.* FROM editions e
WHERE retired=0 AND EXISTS (SELECT 1 FROM selections s WHERE s.attempt_id=e.attempt_id)
  AND (SELECT count(*) FROM fingerprints f WHERE f.attempt_id=e.attempt_id)=9
  AND (SELECT sum(records) FROM fingerprints f WHERE f.attempt_id=e.attempt_id)=expected_rows
  AND (SELECT count(*) FROM source_audit a WHERE a.attempt_id=e.attempt_id)=9;
