-- The reader can inspect compatibility without access to timestamps or ledger writes.
CREATE VIEW chaddr.reader_manifest (version, sha256) AS
    SELECT version, sha256 FROM chaddr.schema_migration@
GRANT SELECT ON chaddr.reader_manifest TO USER chaddrr@

CREATE OR REPLACE PROCEDURE chaddr.record_import_build(IN p_id BIGINT, IN p_version VARCHAR(32), IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    IF p_version IS NULL OR LENGTH(TRIM(p_version))=0 OR p_schema IS NULL OR p_schema<>7 OR
       (SELECT MAX(version) FROM chaddr.schema_migration)<>p_schema THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Importer schema mismatch';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.bulk_lease WHERE attempt_id=p_id) THEN
        INSERT INTO chaddr.bulk_lease VALUES (1,p_id);
    END IF;
    UPDATE chaddr.attempt SET importer_version=p_version,import_schema=p_schema
        WHERE attempt_id=p_id AND state='STAGING' AND importer_version IS NULL;
    IF NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=p_id AND state='STAGING'
                     AND importer_version=p_version AND import_schema=p_schema) THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Attempt build metadata mismatch';
    END IF;
END@

-- Both administrative operations compare the digest the operator inspected with
-- the active digest under the same lock used by PUBLISH. This protects stale plans.
CREATE OR REPLACE PROCEDURE chaddr.manage_edition(IN p_action VARCHAR(8),IN p_target CHAR(64),IN p_expected CHAR(64))
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE active_id BIGINT;
    DECLARE target_id BIGINT;
    DECLARE previous BIGINT;
    IF SESSION_USER<>'CHADDRM' OR (SELECT MAX(version) FROM chaddr.schema_migration)<>7 THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Expected migration owner and compatible schema';
    END IF;
    SELECT edition_id INTO active_id FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF p_expected IS NULL OR NOT EXISTS (SELECT 1 FROM chaddr.attempt
                WHERE attempt_id=active_id AND archive_sha256=p_expected) THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Active digest differs from expected';
    END IF;
    SET target_id=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=p_target
        AND (import_schema IS NULL OR import_schema BETWEEN 1 AND 7)
        AND (retired_at IS NULL OR p_action='RETIRE'));
    IF target_id IS NULL THEN
        SIGNAL SQLSTATE '75022' SET MESSAGE_TEXT='Target must be a retained validated edition';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.bulk_lease) THEN
        SIGNAL SQLSTATE '75026' SET MESSAGE_TEXT='Wait for the bulk import or reconcile its receipt';
    END IF;
    IF p_action='ACTIVATE' THEN
        IF target_id<>active_id THEN
            UPDATE chaddr.publication SET edition_id=target_id WHERE slot=1;
        END IF;
    ELSEIF p_action='RETIRE' THEN
        SET previous=(SELECT previous_id FROM chaddr.edition_change ORDER BY change_id DESC FETCH FIRST 1 ROW ONLY);
        IF target_id=active_id OR target_id=previous THEN
            SIGNAL SQLSTATE '75023' SET MESSAGE_TEXT='Active and previous editions are protected';
        END IF;
        UPDATE chaddr.attempt SET retired_at=COALESCE(retired_at,CURRENT TIMESTAMP) WHERE attempt_id=target_id;
    ELSE
        SIGNAL SQLSTATE '75024' SET MESSAGE_TEXT='Unknown management operation';
    END IF;
END@
GRANT EXECUTE ON PROCEDURE chaddr.record_import_build TO USER chaddrw@
