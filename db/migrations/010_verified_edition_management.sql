-- Keep the immutable 008 and 009 seals. The owner installs the tenth
-- reference in the same transaction as its corresponding ledger entry.
CREATE TABLE chaddr.management_migration (
    version INTEGER NOT NULL PRIMARY KEY CHECK (version=10),
    sha256 CHAR(64) NOT NULL
)@
CREATE OR REPLACE VIEW chaddr.compatible_schema (matched) AS
SELECT COUNT(*) FROM chaddr.schema_migration m JOIN (
    SELECT version,sha256 FROM chaddr.expected_migration UNION ALL
    SELECT version,sha256 FROM chaddr.verification_migration UNION ALL
    SELECT version,sha256 FROM chaddr.management_migration
) e ON m.version=e.version AND m.sha256=e.sha256
HAVING COUNT(*)=10 AND (SELECT COUNT(*) FROM chaddr.schema_migration)=10@

-- New attempts must name the installed version. Both generations of
-- verified imports retain the same contract and require their own evidence.
CREATE OR REPLACE VIEW chaddr.admitted_import (attempt_id) AS
SELECT a.attempt_id FROM chaddr.attempt a
JOIN chaddr.input_source s ON s.attempt_id=a.attempt_id
JOIN chaddr.bulk_lease l ON l.attempt_id=a.attempt_id
WHERE a.state='STAGING' AND a.import_schema=10 AND LENGTH(TRIM(a.importer_version))>0
    AND a.admitted_generation IS NOT NULL AND EXISTS (SELECT 1 FROM chaddr.compatible_schema)@
GRANT SELECT ON chaddr.admitted_import TO USER chaddrw@
CREATE OR REPLACE PROCEDURE chaddr.record_import_build(IN p_id BIGINT,IN p_version VARCHAR(32),IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    CALL chaddr.lock_directory();
    IF p_schema IS NULL OR p_schema<>10 OR p_version IS NULL OR LENGTH(TRIM(p_version))=0
        OR NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=p_id AND state='STAGING'
            AND (importer_version IS NULL OR (importer_version=p_version AND import_schema=p_schema))) THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Invalid attempt or importer build';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.bulk_lease WHERE attempt_id=p_id) THEN
        INSERT INTO chaddr.bulk_lease VALUES (1,p_id);
    END IF;
    UPDATE chaddr.attempt SET importer_version=p_version,import_schema=p_schema
        WHERE attempt_id=p_id AND importer_version IS NULL;
END@
CREATE OR REPLACE VIEW chaddr.completed_import (attempt_id) AS
SELECT a.attempt_id FROM chaddr.attempt a JOIN chaddr.edition_change c
    ON c.selected_id=a.attempt_id AND c.generation=a.admitted_generation+1
WHERE a.state='PUBLISHED' AND c.previous_id IS NOT DISTINCT FROM a.previous_id
    AND (a.import_schema=8 OR (a.import_schema IN (9,10) AND EXISTS (
        SELECT 1 FROM chaddr.verification v WHERE v.attempt_id=a.attempt_id
        AND v.archive_sha256=a.archive_sha256 AND v.member_sha256=a.member_sha256))) AND LENGTH(TRIM(a.importer_version))>0
    AND EXISTS (SELECT 1 FROM chaddr.input_source s WHERE s.attempt_id=a.attempt_id)
    AND NOT EXISTS (SELECT 1 FROM chaddr.bulk_lease l WHERE l.attempt_id=a.attempt_id)
    AND (SELECT COUNT(*) FROM chaddr.audit x WHERE x.attempt_id=a.attempt_id)=9@
GRANT SELECT ON chaddr.completed_import TO USER chaddrw@

CREATE OR REPLACE TRIGGER chaddr.require_verification NO CASCADE BEFORE UPDATE OF state ON chaddr.attempt
REFERENCING NEW AS n FOR EACH ROW
WHEN (n.state='PUBLISHED' AND (n.import_schema IS DISTINCT FROM 10 OR NOT EXISTS (
    SELECT 1 FROM chaddr.verification v WHERE v.attempt_id=n.attempt_id
    AND v.archive_sha256=n.archive_sha256 AND v.member_sha256=n.member_sha256)))
SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='First publication requires independent verification'@

CREATE OR REPLACE TRIGGER chaddr.check_selection NO CASCADE BEFORE UPDATE OF edition_id ON chaddr.publication
REFERENCING NEW AS n FOR EACH ROW
WHEN (EXISTS (SELECT 1 FROM chaddr.attempt a WHERE a.attempt_id=n.edition_id
    AND a.import_schema IN (9,10) AND NOT EXISTS (SELECT 1 FROM chaddr.verification v
        WHERE v.attempt_id=a.attempt_id AND v.archive_sha256=a.archive_sha256
        AND v.member_sha256=a.member_sha256)))
SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='Missing verification for selected edition'@

-- 008 rejected all editions produced after schema 008, including
-- independently verified ones. Preserve the old lock order and guards.
CREATE OR REPLACE PROCEDURE chaddr.manage_edition_at(IN p_action VARCHAR(8),IN p_target CHAR(64),IN p_expected CHAR(64),IN p_generation BIGINT)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    DECLARE active_id BIGINT;
    DECLARE target_id BIGINT;
    DECLARE previous BIGINT;
    DECLARE changed BIGINT;
    CALL chaddr.lock_directory();
    IF SESSION_USER<>'CHADDRM' THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Expected migration owner and compatible schema';
    END IF;
    SELECT edition_id INTO active_id FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF (p_generation IS NOT NULL AND p_generation<>(SELECT generation FROM chaddr.publication))
        OR p_expected IS NULL OR NOT EXISTS (SELECT 1 FROM chaddr.attempt
                WHERE attempt_id=active_id AND archive_sha256=p_expected) THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Active digest differs from expected';
    END IF;
    SET target_id=(SELECT attempt_id FROM chaddr.attempt a WHERE published_digest=p_target
        AND (import_schema IS NULL OR import_schema BETWEEN 1 AND 8
            OR (import_schema IN (9,10) AND EXISTS (
                SELECT 1 FROM chaddr.completed_import c WHERE c.attempt_id=a.attempt_id)))
        AND (retired_at IS NULL OR p_action='RETIRE'));
    IF target_id IS NULL THEN
        SIGNAL SQLSTATE '75022' SET MESSAGE_TEXT='Target must be a retained validated edition';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.bulk_lease) THEN
        SIGNAL SQLSTATE '75026' SET MESSAGE_TEXT='Wait for the bulk import or reconcile its receipt';
    END IF;
    IF p_action='ACTIVATE' THEN
        IF target_id<>active_id THEN
            UPDATE chaddr.publication SET edition_id=target_id,generation=generation+1 WHERE slot=1;
            GET DIAGNOSTICS changed = ROW_COUNT;
            IF changed<>1 OR NOT EXISTS (SELECT 1 FROM chaddr.publication_status) THEN
                SIGNAL SQLSTATE '75028' SET MESSAGE_TEXT='Activation transition incomplete';
            END IF;
        END IF;
    ELSEIF p_action='RETIRE' THEN
        SET previous=(SELECT previous_id FROM chaddr.edition_change ORDER BY generation DESC NULLS LAST,change_id DESC FETCH FIRST 1 ROW ONLY);
        IF target_id=active_id OR target_id=previous THEN
            SIGNAL SQLSTATE '75023' SET MESSAGE_TEXT='Active and previous editions are protected';
        END IF;
        UPDATE chaddr.attempt SET retired_at=COALESCE(retired_at,CURRENT TIMESTAMP) WHERE attempt_id=target_id;
    ELSE
        SIGNAL SQLSTATE '75024' SET MESSAGE_TEXT='Unknown management operation';
    END IF;
END@
