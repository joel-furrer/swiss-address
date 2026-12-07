-- Preserve attempt metadata and validation evidence after reclaiming row storage.
ALTER TABLE chaddr.attempt ADD COLUMN retired_at TIMESTAMP@
ALTER TABLE chaddr.attempt ADD COLUMN importer_version VARCHAR(32)@
ALTER TABLE chaddr.attempt ADD COLUMN import_schema INTEGER@

-- Direct staging probes may coexist. Only one full importer can own bulk loading.
CREATE TABLE chaddr.bulk_lease (
    slot SMALLINT NOT NULL PRIMARY KEY CHECK (slot=1),
    attempt_id BIGINT NOT NULL UNIQUE REFERENCES chaddr.attempt
)@
CREATE TRIGGER chaddr.release_bulk_writer AFTER UPDATE OF state ON chaddr.attempt
    REFERENCING OLD AS o NEW AS n FOR EACH ROW WHEN (o.state='STAGING' AND n.state<>'STAGING')
    BEGIN ATOMIC
        DELETE FROM chaddr.bulk_lease WHERE attempt_id=n.attempt_id;
    END@

CREATE TABLE chaddr.edition_change (
    change_id BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    previous_id BIGINT REFERENCES chaddr.attempt,
    selected_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    changed_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP
)@
INSERT INTO chaddr.edition_change(previous_id,selected_id)
    SELECT a.previous_id,a.attempt_id FROM chaddr.attempt a JOIN chaddr.publication p
    ON a.attempt_id=p.edition_id@

CREATE TRIGGER chaddr.record_selection AFTER UPDATE OF edition_id ON chaddr.publication
    REFERENCING OLD AS o NEW AS n FOR EACH ROW WHEN (n.edition_id IS DISTINCT FROM o.edition_id)
    BEGIN ATOMIC
        INSERT INTO chaddr.edition_change(previous_id,selected_id) VALUES(o.edition_id,n.edition_id);
    END@

-- PUBLISH holds the exclusive pointer lock before it transitions the candidate.
CREATE TRIGGER chaddr.check_chronology NO CASCADE BEFORE UPDATE OF state ON chaddr.attempt
    REFERENCING NEW AS n FOR EACH ROW WHEN (n.state='PUBLISHED')
    BEGIN ATOMIC
        IF EXISTS (SELECT 1 FROM chaddr.attempt a WHERE a.attempt_id=n.previous_id AND a.effective_date>=n.effective_date)
           OR EXISTS (SELECT 1 FROM chaddr.attempt a WHERE a.state='PUBLISHED' AND a.effective_date=n.effective_date
                      AND a.archive_sha256<>n.archive_sha256) THEN
            SIGNAL SQLSTATE '75020' SET MESSAGE_TEXT='Older or conflicting effective date';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.editions AS
SELECT a.attempt_id,a.archive_sha256,a.member_sha256,a.member_name,a.effective_date,
       a.edition_code,a.expected_rows,
       SMALLINT(CASE WHEN p.edition_id=a.attempt_id THEN 1 ELSE 0 END) AS is_current
FROM chaddr.attempt a CROSS JOIN chaddr.publication p
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@

CREATE PROCEDURE chaddr.record_import_build(IN p_id BIGINT, IN p_version VARCHAR(32), IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    IF p_version IS NULL OR LENGTH(TRIM(p_version))=0 OR p_schema IS NULL OR p_schema<>5 OR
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
CREATE PROCEDURE chaddr.manage_edition(IN p_action VARCHAR(8),IN p_target CHAR(64),IN p_expected CHAR(64))
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE active_id BIGINT;
    DECLARE target_id BIGINT;
    DECLARE previous BIGINT;
    IF SESSION_USER<>'CHADDRM' OR (SELECT MAX(version) FROM chaddr.schema_migration)<>5 THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Expected migration owner and compatible schema';
    END IF;
    SELECT edition_id INTO active_id FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF p_expected IS NULL OR NOT EXISTS (SELECT 1 FROM chaddr.attempt
                WHERE attempt_id=active_id AND archive_sha256=p_expected) THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Active digest differs from expected';
    END IF;
    SET target_id=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=p_target
        AND (import_schema IS NULL OR import_schema BETWEEN 1 AND 5)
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
GRANT SELECT ON chaddr.editions TO USER chaddrr, USER chaddrw@
GRANT SELECT ON chaddr.edition_change TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.record_import_build TO USER chaddrw@

CREATE OR REPLACE PROCEDURE chaddr.begin_import (
    IN p_archive CHAR(64), IN p_member CHAR(64), IN p_name VARCHAR(256),
    IN p_date CHAR(8), IN p_code VARCHAR(6), IN p_rows BIGINT,
    OUT attempt_id_out BIGINT, OUT disposition VARCHAR(12)
)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE previous BIGINT;
    IF p_archive IS NULL OR p_member IS NULL OR p_rows IS NULL OR p_rows < 1
       OR NOT REGEXP_LIKE(p_archive,'^[a-f0-9]{64}$')
       OR NOT REGEXP_LIKE(p_member,'^[a-f0-9]{64}$') THEN
        SIGNAL SQLSTATE '75010' SET MESSAGE_TEXT='Invalid attempt manifest';
    END IF;
    SELECT edition_id INTO previous FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP SHARE LOCKS;
    SELECT MAX(attempt_id) INTO attempt_id_out FROM chaddr.attempt WHERE published_digest=p_archive;
    IF attempt_id_out IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=attempt_id_out AND retired_at IS NOT NULL) THEN
            SIGNAL SQLSTATE '75025' SET MESSAGE_TEXT='Matching archive has been retired';
        END IF;
        SET disposition='PUBLISHED';
    ELSE
        INSERT INTO chaddr.attempt
            (archive_sha256, member_sha256, member_name, effective_date, edition_code, expected_rows, previous_id)
            VALUES (p_archive,p_member,p_name,p_date,p_code,p_rows,previous);
        SET attempt_id_out = BIGINT(IDENTITY_VAL_LOCAL());
        SET disposition='NEW';
    END IF;
END@

GRANT EXECUTE ON PROCEDURE chaddr.begin_import TO USER chaddrw@
