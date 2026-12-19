-- 008 constrained its reference to versions 1..8. Keep that reference
-- intact and install the ninth digest in the same transaction as the DDL.
CREATE TABLE chaddr.verification_migration (
    version INTEGER NOT NULL PRIMARY KEY CHECK (version=9),
    sha256 CHAR(64) NOT NULL
)@
CREATE OR REPLACE VIEW chaddr.compatible_schema (matched) AS
SELECT COUNT(*) FROM chaddr.schema_migration m JOIN (
    SELECT version,sha256 FROM chaddr.expected_migration UNION ALL
    SELECT version,sha256 FROM chaddr.verification_migration
) e ON m.version=e.version AND m.sha256=e.sha256
HAVING COUNT(*)=9 AND (SELECT COUNT(*) FROM chaddr.schema_migration)=9@
GRANT SELECT ON chaddr.reader_manifest TO USER chaddrv@

-- One immutable success per attempt. No pending or transferable approvals.
-- Family order is 00..08. The field digest covers both identical streams.
CREATE TABLE chaddr.verification (
    attempt_id BIGINT NOT NULL PRIMARY KEY REFERENCES chaddr.attempt,
    contract SMALLINT NOT NULL CHECK (contract=1),
    archive_sha256 CHAR(64) NOT NULL,
    member_sha256 CHAR(64) NOT NULL,
    manifest_sha256 CHAR(64) NOT NULL,
    receipt_sha256 CHAR(64) NOT NULL,
    fields_sha256 CHAR(64) NOT NULL,
    family_counts VARCHAR(180) NOT NULL,
    verified_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP
)@

CREATE OR REPLACE VIEW chaddr.admitted_import (attempt_id) AS
SELECT a.attempt_id FROM chaddr.attempt a
JOIN chaddr.input_source s ON s.attempt_id=a.attempt_id
JOIN chaddr.bulk_lease l ON l.attempt_id=a.attempt_id
WHERE a.state='STAGING' AND a.import_schema=9 AND LENGTH(TRIM(a.importer_version))>0
    AND a.admitted_generation IS NOT NULL AND EXISTS (SELECT 1 FROM chaddr.compatible_schema)@
GRANT SELECT ON chaddr.admitted_import TO USER chaddrw@
CREATE OR REPLACE PROCEDURE chaddr.record_import_build(IN p_id BIGINT,IN p_version VARCHAR(32),IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    CALL chaddr.lock_directory();
    IF p_schema IS NULL OR p_schema<>9 OR p_version IS NULL OR LENGTH(TRIM(p_version))=0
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
    AND (a.import_schema=8 OR (a.import_schema=9 AND EXISTS (
        SELECT 1 FROM chaddr.verification v WHERE v.attempt_id=a.attempt_id
        AND v.archive_sha256=a.archive_sha256 AND v.member_sha256=a.member_sha256))) AND LENGTH(TRIM(a.importer_version))>0
    AND EXISTS (SELECT 1 FROM chaddr.input_source s WHERE s.attempt_id=a.attempt_id)
    AND NOT EXISTS (SELECT 1 FROM chaddr.bulk_lease l WHERE l.attempt_id=a.attempt_id)
    AND (SELECT COUNT(*) FROM chaddr.audit x WHERE x.attempt_id=a.attempt_id)=9@
GRANT SELECT ON chaddr.completed_import TO USER chaddrw@

-- The existing procedure remains the only implementation of publication.
-- Even its definer cannot accidentally take the old path without evidence.
-- Preserve the existing grant. Direct calls lack the transaction-local evidence.
CREATE TRIGGER chaddr.require_verification NO CASCADE BEFORE UPDATE OF state ON chaddr.attempt
REFERENCING NEW AS n FOR EACH ROW
WHEN (n.state='PUBLISHED' AND (n.import_schema IS DISTINCT FROM 9 OR NOT EXISTS (
    SELECT 1 FROM chaddr.verification v WHERE v.attempt_id=n.attempt_id
    AND v.archive_sha256=n.archive_sha256 AND v.member_sha256=n.member_sha256)))
SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='First publication requires independent verification'@

CREATE TRIGGER chaddr.check_selection NO CASCADE BEFORE UPDATE OF edition_id ON chaddr.publication
REFERENCING NEW AS n FOR EACH ROW
WHEN (EXISTS (SELECT 1 FROM chaddr.attempt a WHERE a.attempt_id=n.edition_id
    AND a.import_schema=9 AND NOT EXISTS (SELECT 1 FROM chaddr.verification v
        WHERE v.attempt_id=a.attempt_id AND v.archive_sha256=a.archive_sha256
        AND v.member_sha256=a.member_sha256)))
SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='Missing verification for selected edition'@

-- Db2 can evaluate a BEFORE trigger before waiting for the table IX
-- lock. Recheck admission after the physical write, while holding IX.
-- A queued insert must roll back if publication or failure won the race.
CREATE TRIGGER chaddr.confirm_00 AFTER INSERT ON chaddr.r00
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_01 AFTER INSERT ON chaddr.r01
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_02 AFTER INSERT ON chaddr.r02
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_03 AFTER INSERT ON chaddr.r03
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_04 AFTER INSERT ON chaddr.r04
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_05 AFTER INSERT ON chaddr.r05
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_06 AFTER INSERT ON chaddr.r06
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_07 AFTER INSERT ON chaddr.r07
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@
CREATE TRIGGER chaddr.confirm_08 AFTER INSERT ON chaddr.r08
REFERENCING NEW AS n FOR EACH ROW
WHEN (NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id))
SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt closed before insert completed'@

-- Acquired before the first comparison. Shared locks admit active readers
-- and exclude INSERT/IMPORT through publication or rollback.
CREATE PROCEDURE chaddr.freeze_import()
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    LOCK TABLE chaddr.r00 IN SHARE MODE;
    LOCK TABLE chaddr.r01 IN SHARE MODE;
    LOCK TABLE chaddr.r02 IN SHARE MODE;
    LOCK TABLE chaddr.r03 IN SHARE MODE;
    LOCK TABLE chaddr.r04 IN SHARE MODE;
    LOCK TABLE chaddr.r05 IN SHARE MODE;
    LOCK TABLE chaddr.r06 IN SHARE MODE;
    LOCK TABLE chaddr.r07 IN SHARE MODE;
    LOCK TABLE chaddr.r08 IN SHARE MODE;
END@
GRANT EXECUTE ON PROCEDURE chaddr.freeze_import TO USER chaddrv@

-- Exact UTF-8 bytes, including trailing spaces. '-' means SQL NULL.
CREATE VIEW chaddr.verify_00 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.vdat),'-')||':'||
    COALESCE(HEX(r.zcode),'-')
FROM chaddr.r00 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_00 TO USER chaddrv@
CREATE VIEW chaddr.verify_01 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.onrp),'-')||':'||
    COALESCE(HEX(r.bfsnr),'-')||':'||
    COALESCE(HEX(r.plz_typ),'-')||':'||
    COALESCE(HEX(r.postleitzahl),'-')||':'||
    COALESCE(HEX(r.plz_zz),'-')||':'||
    COALESCE(HEX(r.gplz),'-')||':'||
    COALESCE(HEX(r.ortbez18),'-')||':'||
    COALESCE(HEX(r.ortbez27),'-')||':'||
    COALESCE(HEX(r.kanton),'-')||':'||
    COALESCE(HEX(r.sprachcode),'-')||':'||
    COALESCE(HEX(r.sprachcode_abw),'-')||':'||
    COALESCE(HEX(r.briefz_durch),'-')||':'||
    COALESCE(HEX(r.gilt_ab_dat),'-')||':'||
    COALESCE(HEX(r.plz_briefzust),'-')||':'||
    COALESCE(HEX(r.plz_coff),'-')
FROM chaddr.r01 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_01 TO USER chaddrv@
CREATE VIEW chaddr.verify_02 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.onrp),'-')||':'||
    COALESCE(HEX(r.laufnummer),'-')||':'||
    COALESCE(HEX(r.beztyp),'-')||':'||
    COALESCE(HEX(r.sprachcode),'-')||':'||
    COALESCE(HEX(r.ortbez18),'-')||':'||
    COALESCE(HEX(r.ortbez27),'-')
FROM chaddr.r02 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_02 TO USER chaddrv@
CREATE VIEW chaddr.verify_03 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.bfsnr),'-')||':'||
    COALESCE(HEX(r.gemeindename),'-')||':'||
    COALESCE(HEX(r.kanton),'-')||':'||
    COALESCE(HEX(r.agglonr),'-')
FROM chaddr.r03 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_03 TO USER chaddrv@
CREATE VIEW chaddr.verify_04 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.strid),'-')||':'||
    COALESCE(HEX(r.onrp),'-')||':'||
    COALESCE(HEX(r.strbezk),'-')||':'||
    COALESCE(HEX(r.strbezl),'-')||':'||
    COALESCE(HEX(r.strbez2k),'-')||':'||
    COALESCE(HEX(r.strbez2l),'-')||':'||
    COALESCE(HEX(r.str_lok_typ),'-')||':'||
    COALESCE(HEX(r.strbez_spc),'-')||':'||
    COALESCE(HEX(r.strbez_coff),'-')||':'||
    COALESCE(HEX(r.str_ganzfach),'-')||':'||
    COALESCE(HEX(r.str_fach_onrp),'-')
FROM chaddr.r04 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_04 TO USER chaddrv@
CREATE VIEW chaddr.verify_05 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.strid_alt),'-')||':'||
    COALESCE(HEX(r.strid),'-')||':'||
    COALESCE(HEX(r.strtyp),'-')||':'||
    COALESCE(HEX(r.strbezak),'-')||':'||
    COALESCE(HEX(r.strbezal),'-')||':'||
    COALESCE(HEX(r.strbeza2k),'-')||':'||
    COALESCE(HEX(r.strbeza2l),'-')||':'||
    COALESCE(HEX(r.str_lok_typ),'-')||':'||
    COALESCE(HEX(r.strbez_spc),'-')
FROM chaddr.r05 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_05 TO USER chaddrv@
CREATE VIEW chaddr.verify_06 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.hauskey),'-')||':'||
    COALESCE(HEX(r.strid),'-')||':'||
    COALESCE(HEX(r.hnr),'-')||':'||
    COALESCE(HEX(r.hnra),'-')||':'||
    COALESCE(HEX(r.hnr_coff),'-')||':'||
    COALESCE(HEX(r.ganzfach),'-')||':'||
    COALESCE(HEX(r.fach_onrp),'-')
FROM chaddr.r06 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_06 TO USER chaddrv@
CREATE VIEW chaddr.verify_07 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.hauskey_alt),'-')||':'||
    COALESCE(HEX(r.hauskey),'-')||':'||
    COALESCE(HEX(r.geb_bez_alt),'-')||':'||
    COALESCE(HEX(r.gebtyp),'-')
FROM chaddr.r07 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_07 TO USER chaddrv@
CREATE VIEW chaddr.verify_08 (attempt_id,record_no,encoded) AS
SELECT r.attempt_id,r.record_no,
    COALESCE(HEX(r.hauskey),'-')||':'||
    COALESCE(HEX(r.aplz),'-')||':'||
    COALESCE(HEX(r.bbz_plz),'-')||':'||
    COALESCE(HEX(r.botenbez),'-')||':'||
    COALESCE(HEX(r.etappen_nr),'-')||':'||
    COALESCE(HEX(r.lauf_nr),'-')||':'||
    COALESCE(HEX(r.ndepot),'-')
FROM chaddr.r08 r JOIN chaddr.admitted_import a ON a.attempt_id=r.attempt_id@
GRANT SELECT ON chaddr.verify_08 TO USER chaddrv@

-- CHADDRV attests external facts. The database independently matches the
-- admission, source, nine counts and every existing publication prerequisite.
CREATE PROCEDURE chaddr.publish_verified (
    IN p_id BIGINT, IN p_archive CHAR(64), IN p_member CHAR(64),
    IN p_name VARCHAR(256), IN p_date CHAR(8), IN p_code VARCHAR(6),
    IN p_rows BIGINT, IN p_source VARCHAR(1024), IN p_zip BIGINT, IN p_bytes BIGINT,
    IN p_manifest CHAR(64), IN p_receipt CHAR(64), IN p_fields CHAR(64),
    IN p_counts VARCHAR(180)
)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    CALL chaddr.lock_directory();
    CALL chaddr.freeze_import();
    IF NOT EXISTS (
        SELECT 1 FROM chaddr.admitted_import i
        JOIN chaddr.attempt a ON a.attempt_id=i.attempt_id
        JOIN chaddr.input_source s ON s.attempt_id=i.attempt_id
        WHERE i.attempt_id=p_id AND a.archive_sha256=p_archive AND a.member_sha256=p_member
        AND HEX(a.member_name)=HEX(p_name) AND a.effective_date=p_date
        AND HEX(a.edition_code)=HEX(p_code) AND a.expected_rows=p_rows
        AND HEX(s.source_name)=HEX(p_source) AND s.archive_bytes=p_zip AND s.member_bytes=p_bytes
        AND REGEXP_LIKE(p_manifest,'^[a-f0-9]{64}\z')
        AND REGEXP_LIKE(p_receipt,'^[a-f0-9]{64}\z')
        AND REGEXP_LIKE(p_fields,'^[a-f0-9]{64}\z')
        AND p_counts=(
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r00 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r01 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r02 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r03 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r04 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r05 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r06 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r07 WHERE attempt_id=p_id)||','||
            (SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.r08 WHERE attempt_id=p_id))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Verification does not match admitted attempt';
    END IF;
    INSERT INTO chaddr.verification (attempt_id,contract,archive_sha256,member_sha256,
        manifest_sha256,receipt_sha256,fields_sha256,family_counts)
        VALUES(p_id,1,p_archive,p_member,p_manifest,p_receipt,p_fields,p_counts);
    CALL chaddr.publish(p_id);
END@
GRANT EXECUTE ON PROCEDURE chaddr.publish_verified TO USER chaddrv@
