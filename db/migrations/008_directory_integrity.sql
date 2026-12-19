-- The owner inserts the compiled digests in the migration transaction. Keeping
-- them outside the script avoids a self-referential checksum of this file.
CREATE TABLE chaddr.expected_migration (
    version INTEGER NOT NULL PRIMARY KEY CHECK (version BETWEEN 1 AND 8),
    sha256 CHAR(64) NOT NULL
)@
CREATE VIEW chaddr.compatible_schema (matched) AS
SELECT COUNT(*) FROM chaddr.schema_migration m JOIN chaddr.expected_migration e
    ON m.version=e.version AND m.sha256=e.sha256
HAVING COUNT(*)=8 AND (SELECT COUNT(*) FROM chaddr.schema_migration)=8@

-- A damaged 008 missing the last ledger row must never look like a valid 007.
CREATE OR REPLACE VIEW chaddr.reader_manifest (version,sha256) AS
SELECT version,sha256 FROM chaddr.schema_migration
WHERE EXISTS (SELECT 1 FROM chaddr.compatible_schema)@
GRANT SELECT ON chaddr.reader_manifest TO USER chaddrr, USER chaddrw@

-- Generation zero denotes the cutover, including an empty directory. Never
-- assign invented generations to pre-cutover attempts or historical changes.
ALTER TABLE chaddr.publication ADD COLUMN generation BIGINT NOT NULL DEFAULT 0@
ALTER TABLE chaddr.attempt ADD COLUMN admitted_generation BIGINT@
ALTER TABLE chaddr.edition_change ADD COLUMN generation BIGINT@
CREATE UNIQUE INDEX chaddr.one_change_per_generation ON chaddr.edition_change(generation) EXCLUDE NULL KEYS@
CREATE OR REPLACE TRIGGER chaddr.record_selection AFTER UPDATE OF edition_id ON chaddr.publication
    REFERENCING OLD AS o NEW AS n FOR EACH ROW WHEN (n.edition_id IS DISTINCT FROM o.edition_id)
    BEGIN ATOMIC
        IF n.edition_id IS NULL OR n.generation<>o.generation+1 OR NOT EXISTS (
            SELECT 1 FROM chaddr.attempt WHERE attempt_id=n.edition_id AND state='PUBLISHED' AND retired_at IS NULL
        ) THEN
            SIGNAL SQLSTATE '75028' SET MESSAGE_TEXT='Invalid selection transition';
        END IF;
        INSERT INTO chaddr.edition_change(previous_id,selected_id,generation)
            VALUES(o.edition_id,n.edition_id,n.generation);
    END@
CREATE TRIGGER chaddr.protect_slot NO CASCADE BEFORE DELETE ON chaddr.publication
    FOR EACH ROW
    SIGNAL SQLSTATE '75028' SET MESSAGE_TEXT='Directory control row cannot be deleted'@

CREATE VIEW chaddr.publication_status (generation) AS
SELECT p.generation FROM chaddr.publication p WHERE p.slot=1
AND p.generation=COALESCE((SELECT MAX(generation) FROM chaddr.edition_change),0) AND (
    (p.edition_id IS NULL AND p.generation=0 AND NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE state='PUBLISHED'))
    OR (EXISTS (SELECT 1 FROM chaddr.attempt a WHERE a.attempt_id=p.edition_id
            AND a.state='PUBLISHED' AND a.retired_at IS NULL)
        AND p.edition_id=(SELECT selected_id FROM chaddr.edition_change
            ORDER BY generation DESC NULLS LAST,change_id DESC FETCH FIRST 1 ROW ONLY)))@
GRANT SELECT ON chaddr.publication_status TO USER chaddrr@

-- Only these short critical sections take the directory lock. The lease
-- persists across CLP commits. No caller owns this lock for the whole import.
CREATE PROCEDURE chaddr.lock_directory()
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE locked_generation BIGINT;
    LOCK TABLE chaddr.schema_migration IN SHARE MODE;
    IF NOT EXISTS (SELECT 1 FROM chaddr.compatible_schema) THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Migration manifest does not match the approved schema';
    END IF;
    SELECT generation INTO locked_generation FROM chaddr.publication WHERE slot=1
        WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF locked_generation IS NULL OR NOT EXISTS (SELECT 1 FROM chaddr.publication_status) THEN
        SIGNAL SQLSTATE '75028' SET MESSAGE_TEXT='Missing or inconsistent directory selection';
    END IF;
END@

CREATE VIEW chaddr.admitted_import (attempt_id) AS
SELECT a.attempt_id FROM chaddr.attempt a
JOIN chaddr.input_source s ON s.attempt_id=a.attempt_id
JOIN chaddr.bulk_lease l ON l.attempt_id=a.attempt_id
WHERE a.state='STAGING' AND a.import_schema=8 AND LENGTH(TRIM(a.importer_version))>0
    AND a.admitted_generation IS NOT NULL AND EXISTS (SELECT 1 FROM chaddr.compatible_schema)@
GRANT SELECT ON chaddr.admitted_import TO USER chaddrw@

-- Reconciliation after a lost response must work after a subsequent activation.
CREATE VIEW chaddr.completed_import (attempt_id) AS
SELECT a.attempt_id FROM chaddr.attempt a JOIN chaddr.edition_change c
    ON c.selected_id=a.attempt_id AND c.generation=a.admitted_generation+1
WHERE a.state='PUBLISHED' AND c.previous_id IS NOT DISTINCT FROM a.previous_id
    AND a.import_schema=8 AND LENGTH(TRIM(a.importer_version))>0
    AND EXISTS (SELECT 1 FROM chaddr.input_source s WHERE s.attempt_id=a.attempt_id)
    AND NOT EXISTS (SELECT 1 FROM chaddr.bulk_lease l WHERE l.attempt_id=a.attempt_id)
    AND (SELECT COUNT(*) FROM chaddr.audit x WHERE x.attempt_id=a.attempt_id)=9@
GRANT SELECT ON chaddr.completed_import TO USER chaddrw@

CREATE OR REPLACE PROCEDURE chaddr.begin_import (
    IN p_archive CHAR(64), IN p_member CHAR(64), IN p_name VARCHAR(256),
    IN p_date CHAR(8), IN p_code VARCHAR(6), IN p_rows BIGINT,
    OUT attempt_id_out BIGINT, OUT disposition VARCHAR(12)
)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    CALL chaddr.lock_directory();
    IF p_archive IS NULL OR p_member IS NULL OR p_rows IS NULL OR p_rows<1
        OR NOT REGEXP_LIKE(p_archive,'^[a-f0-9]{64}\z') OR NOT REGEXP_LIKE(p_member,'^[a-f0-9]{64}\z')
        OR p_name IS NULL OR LENGTH(TRIM(p_name))=0 OR LOCATE('/',p_name)>0
        OR p_code IS NULL OR NOT REGEXP_LIKE(p_code,'^[0-9]{1,6}\z')
        OR p_date IS NULL OR NOT REGEXP_LIKE(p_date,'^[0-9]{8}\z') THEN
        SIGNAL SQLSTATE '75010' SET MESSAGE_TEXT='Invalid attempt manifest';
    END IF;
    IF VARCHAR_FORMAT(DATE(SUBSTR(p_date,1,4)||'-'||SUBSTR(p_date,5,2)||'-'||SUBSTR(p_date,7,2)),'YYYYMMDD')<>p_date THEN
        SIGNAL SQLSTATE '75010' SET MESSAGE_TEXT='Invalid effective date';
    END IF;
    SET attempt_id_out=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=p_archive);
    IF attempt_id_out IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=attempt_id_out AND retired_at IS NOT NULL) THEN
            SIGNAL SQLSTATE '75025' SET MESSAGE_TEXT='Matching archive has been retired';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=attempt_id_out
            AND member_sha256=p_member AND HEX(member_name)=HEX(p_name)
            AND effective_date=p_date AND edition_code=p_code AND expected_rows=p_rows
            AND (admitted_generation IS NULL OR EXISTS (
                SELECT 1 FROM chaddr.completed_import WHERE attempt_id=attempt_id_out))) THEN
            SIGNAL SQLSTATE '75029' SET MESSAGE_TEXT='Published manifest differs from replay';
        END IF;
        SET disposition='PUBLISHED';
    ELSE
        INSERT INTO chaddr.attempt (archive_sha256,member_sha256,member_name,effective_date,
            edition_code,expected_rows,previous_id,admitted_generation)
        VALUES(p_archive,p_member,p_name,p_date,p_code,p_rows,
            (SELECT edition_id FROM chaddr.publication WHERE slot=1),
            (SELECT generation FROM chaddr.publication WHERE slot=1));
        SET attempt_id_out=BIGINT(IDENTITY_VAL_LOCAL());
        SET disposition='NEW';
    END IF;
END@

CREATE OR REPLACE PROCEDURE chaddr.record_import_build(IN p_id BIGINT,IN p_version VARCHAR(32),IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    CALL chaddr.lock_directory();
    IF p_schema IS NULL OR p_schema<>8 OR p_version IS NULL OR LENGTH(TRIM(p_version))=0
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

CREATE OR REPLACE PROCEDURE chaddr.register_input (
    IN p_id BIGINT, IN p_archive CHAR(64), IN p_member CHAR(64), IN p_source VARCHAR(1024),
    IN p_archive_bytes BIGINT, IN p_member_bytes BIGINT
)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    DECLARE current_state VARCHAR(12);
    CALL chaddr.lock_directory();
    SELECT state INTO current_state FROM chaddr.attempt
        WHERE attempt_id=p_id AND archive_sha256=p_archive AND member_sha256=p_member
        WITH RS USE AND KEEP UPDATE LOCKS;
    IF current_state IS NULL THEN
        SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Attempt or input digests do not match';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.input_source WHERE attempt_id=p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM chaddr.input_source
            WHERE attempt_id=p_id AND HEX(source_name)=HEX(p_source)
              AND archive_bytes=p_archive_bytes AND member_bytes=p_member_bytes) THEN
            SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Recorded input provenance differs';
        END IF;
    ELSE
        IF current_state <> 'STAGING' THEN
            SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Missing input metadata for a closed attempt';
        END IF;
        INSERT INTO chaddr.input_source(attempt_id,source_name,archive_bytes,member_bytes)
            VALUES (p_id,p_source,p_archive_bytes,p_member_bytes);
    END IF;
END@

-- Keep the original numeric columns, positions, argument shapes and grants.
-- Expose only retained rows, even to a reader querying these views directly.
CREATE OR REPLACE VIEW chaddr.h00 AS
SELECT r.attempt_id, r.record_no, r.vdat, r.zcode
FROM chaddr.r00 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h00 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v00 AS
SELECT r.attempt_id, r.record_no, r.vdat, r.zcode
FROM chaddr.r00 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v00 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_00 NO CASCADE BEFORE INSERT ON chaddr.r00
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h01 AS
SELECT r.attempt_id, r.record_no, r.onrp, r.bfsnr, r.plz_typ, r.postleitzahl, r.plz_zz, r.gplz, r.ortbez18,
    r.ortbez27, r.kanton, r.sprachcode, r.sprachcode_abw, r.briefz_durch, r.gilt_ab_dat,
    r.plz_briefzust, r.plz_coff, r.k_onrp, r.k_bfsnr, r.k_briefz_durch, r.postal6
FROM chaddr.r01 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h01 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v01 AS
SELECT r.attempt_id, r.record_no, r.onrp, r.bfsnr, r.plz_typ, r.postleitzahl, r.plz_zz, r.gplz, r.ortbez18,
    r.ortbez27, r.kanton, r.sprachcode, r.sprachcode_abw, r.briefz_durch, r.gilt_ab_dat,
    r.plz_briefzust, r.plz_coff, r.k_onrp, r.k_bfsnr, r.k_briefz_durch, r.postal6
FROM chaddr.r01 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v01 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_01 NO CASCADE BEFORE INSERT ON chaddr.r01
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h02 AS
SELECT r.attempt_id, r.record_no, r.onrp, r.laufnummer, r.beztyp, r.sprachcode, r.ortbez18, r.ortbez27,
    r.k_onrp, r.k_laufnummer
FROM chaddr.r02 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h02 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v02 AS
SELECT r.attempt_id, r.record_no, r.onrp, r.laufnummer, r.beztyp, r.sprachcode, r.ortbez18, r.ortbez27,
    r.k_onrp, r.k_laufnummer
FROM chaddr.r02 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v02 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_02 NO CASCADE BEFORE INSERT ON chaddr.r02
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h03 AS
SELECT r.attempt_id, r.record_no, r.bfsnr, r.gemeindename, r.kanton, r.agglonr, r.k_bfsnr, r.k_agglonr
FROM chaddr.r03 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h03 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v03 AS
SELECT r.attempt_id, r.record_no, r.bfsnr, r.gemeindename, r.kanton, r.agglonr, r.k_bfsnr, r.k_agglonr
FROM chaddr.r03 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v03 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_03 NO CASCADE BEFORE INSERT ON chaddr.r03
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h04 AS
SELECT r.attempt_id, r.record_no, r.strid, r.onrp, r.strbezk, r.strbezl, r.strbez2k, r.strbez2l,
    r.str_lok_typ, r.strbez_spc, r.strbez_coff, r.str_ganzfach, r.str_fach_onrp, r.k_strid,
    r.k_onrp, r.k_str_fach_onrp
FROM chaddr.r04 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h04 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v04 AS
SELECT r.attempt_id, r.record_no, r.strid, r.onrp, r.strbezk, r.strbezl, r.strbez2k, r.strbez2l,
    r.str_lok_typ, r.strbez_spc, r.strbez_coff, r.str_ganzfach, r.str_fach_onrp, r.k_strid,
    r.k_onrp, r.k_str_fach_onrp
FROM chaddr.r04 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v04 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_04 NO CASCADE BEFORE INSERT ON chaddr.r04
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h05 AS
SELECT r.attempt_id, r.record_no, r.strid_alt, r.strid, r.strtyp, r.strbezak, r.strbezal, r.strbeza2k,
    r.strbeza2l, r.str_lok_typ, r.strbez_spc, r.k_strid_alt, r.k_strid
FROM chaddr.r05 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h05 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v05 AS
SELECT r.attempt_id, r.record_no, r.strid_alt, r.strid, r.strtyp, r.strbezak, r.strbezal, r.strbeza2k,
    r.strbeza2l, r.str_lok_typ, r.strbez_spc, r.k_strid_alt, r.k_strid
FROM chaddr.r05 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v05 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_05 NO CASCADE BEFORE INSERT ON chaddr.r05
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h06 AS
SELECT r.attempt_id, r.record_no, r.hauskey, r.strid, r.hnr, r.hnra, r.hnr_coff, r.ganzfach, r.fach_onrp,
    r.k_hauskey, r.k_strid, r.k_fach_onrp
FROM chaddr.r06 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h06 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v06 AS
SELECT r.attempt_id, r.record_no, r.hauskey, r.strid, r.hnr, r.hnra, r.hnr_coff, r.ganzfach, r.fach_onrp,
    r.k_hauskey, r.k_strid, r.k_fach_onrp
FROM chaddr.r06 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v06 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_06 NO CASCADE BEFORE INSERT ON chaddr.r06
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h07 AS
SELECT r.attempt_id, r.record_no, r.hauskey_alt, r.hauskey, r.geb_bez_alt, r.gebtyp, r.k_hauskey_alt,
    r.k_hauskey
FROM chaddr.r07 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h07 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v07 AS
SELECT r.attempt_id, r.record_no, r.hauskey_alt, r.hauskey, r.geb_bez_alt, r.gebtyp, r.k_hauskey_alt,
    r.k_hauskey
FROM chaddr.r07 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v07 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_07 NO CASCADE BEFORE INSERT ON chaddr.r07
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

CREATE OR REPLACE VIEW chaddr.h08 AS
SELECT r.attempt_id, r.record_no, r.hauskey, r.aplz, r.bbz_plz, r.botenbez, r.etappen_nr, r.lauf_nr,
    r.ndepot, r.k_hauskey
FROM chaddr.r08 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.h08 TO USER chaddrr@
CREATE OR REPLACE VIEW chaddr.v08 AS
SELECT r.attempt_id, r.record_no, r.hauskey, r.aplz, r.bbz_plz, r.botenbez, r.etappen_nr, r.lauf_nr,
    r.ndepot, r.k_hauskey
FROM chaddr.r08 r JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id
JOIN chaddr.publication p ON p.edition_id=a.attempt_id
WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@
GRANT SELECT ON chaddr.v08 TO USER chaddrr@
CREATE OR REPLACE TRIGGER chaddr.open_08 NO CASCADE BEFORE INSERT ON chaddr.r08
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=n.attempt_id) THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed or lacks an admitted build and input';
        END IF;
    END@

-- Drain uncommitted utility inserts before releasing the lease.
CREATE OR REPLACE PROCEDURE chaddr.fail_import(IN p_id BIGINT, IN p_reason VARCHAR(512))
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    DECLARE changed BIGINT;
    CALL chaddr.lock_directory();
    LOCK TABLE chaddr.r00 IN SHARE MODE;
    LOCK TABLE chaddr.r01 IN SHARE MODE;
    LOCK TABLE chaddr.r02 IN SHARE MODE;
    LOCK TABLE chaddr.r03 IN SHARE MODE;
    LOCK TABLE chaddr.r04 IN SHARE MODE;
    LOCK TABLE chaddr.r05 IN SHARE MODE;
    LOCK TABLE chaddr.r06 IN SHARE MODE;
    LOCK TABLE chaddr.r07 IN SHARE MODE;
    LOCK TABLE chaddr.r08 IN SHARE MODE;
    IF p_reason IS NULL OR LENGTH(TRIM(p_reason))=0 THEN
        SIGNAL SQLSTATE '75011' SET MESSAGE_TEXT='Failure reason is required';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=p_id AND state='STAGING') THEN
        UPDATE chaddr.attempt SET state='FAILED',diagnostic=p_reason WHERE attempt_id=p_id AND state='STAGING';
        GET DIAGNOSTICS changed = ROW_COUNT;
        IF changed<>1 OR EXISTS (SELECT 1 FROM chaddr.bulk_lease WHERE attempt_id=p_id) THEN
            SIGNAL SQLSTATE '75012' SET MESSAGE_TEXT='Import failure transition incomplete';
        END IF;
    ELSEIF NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=p_id AND state='FAILED'
            AND HEX(diagnostic)=HEX(p_reason)) THEN
        SIGNAL SQLSTATE '75012' SET MESSAGE_TEXT='Unknown, published or differently failed attempt';
    END IF;
END@

CREATE OR REPLACE PROCEDURE chaddr.publish(IN p_id BIGINT)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN ATOMIC
    DECLARE expected_previous BIGINT;
    DECLARE expected_rows BIGINT;
    DECLARE stage VARCHAR(12);
    DECLARE n BIGINT;
    DECLARE header_date CHAR(8);
    DECLARE header_code VARCHAR(6);
    DECLARE changed BIGINT;
    -- IMPORT/INSERT holds an incompatible intent-exclusive table lock until
    -- commit. Freeze the nine input tables in fixed order before validation.
    CALL chaddr.lock_directory();
    LOCK TABLE chaddr.r00 IN SHARE MODE;
    LOCK TABLE chaddr.r01 IN SHARE MODE;
    LOCK TABLE chaddr.r02 IN SHARE MODE;
    LOCK TABLE chaddr.r03 IN SHARE MODE;
    LOCK TABLE chaddr.r04 IN SHARE MODE;
    LOCK TABLE chaddr.r05 IN SHARE MODE;
    LOCK TABLE chaddr.r06 IN SHARE MODE;
    LOCK TABLE chaddr.r07 IN SHARE MODE;
    LOCK TABLE chaddr.r08 IN SHARE MODE;
    SELECT state, previous_id, a.expected_rows, effective_date, edition_code
        INTO stage, expected_previous, expected_rows, header_date, header_code
        FROM chaddr.attempt a WHERE attempt_id=p_id WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF stage IS NULL OR stage <> 'STAGING' THEN
        SIGNAL SQLSTATE '75012' SET MESSAGE_TEXT='Attempt is missing or already closed';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.admitted_import WHERE attempt_id=p_id) THEN
        SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='Publication requires the matching lease, build and input';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.attempt a JOIN chaddr.publication p
            ON p.generation=a.admitted_generation WHERE a.attempt_id=p_id
            AND p.edition_id IS NOT DISTINCT FROM expected_previous) THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Directory changed during staging';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.attempt WHERE state='PUBLISHED' AND effective_date>=header_date) THEN
        SIGNAL SQLSTATE '75020' SET MESSAGE_TEXT='Automatic publication must advance the highest published date';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.r01 WHERE attempt_id=p_id)
        OR NOT EXISTS (SELECT 1 FROM chaddr.r03 WHERE attempt_id=p_id)
        OR NOT EXISTS (SELECT 1 FROM chaddr.r04 WHERE attempt_id=p_id)
        OR NOT EXISTS (SELECT 1 FROM chaddr.r06 WHERE attempt_id=p_id)
        OR NOT EXISTS (SELECT 1 FROM chaddr.r08 WHERE attempt_id=p_id) THEN
        SIGNAL SQLSTATE '75030' SET MESSAGE_TEXT='Missing mandatory record family';
    END IF;

    -- Wire lengths count decoded characters. Optional empty CSV fields become
    -- NULL. Keep the lexical values, including leading zeroes and spaces.
    IF EXISTS (SELECT 1 FROM chaddr.r00 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(vdat,'^[0-9]{8}\z')
        OR VARCHAR_FORMAT(DATE(SUBSTR(vdat,1,4)||'-'||SUBSTR(vdat,5,2)||'-'||SUBSTR(vdat,7,2)),'YYYYMMDD')<>vdat
        OR NOT REGEXP_LIKE(zcode,'^[0-9]{1,6}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R00 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r01 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(onrp,'^[0-9]{1,10}\z')
        OR NOT REGEXP_LIKE(bfsnr,'^[0-9]{1,10}\z')
        OR NOT REGEXP_LIKE(plz_typ,'^[0-9]{1,2}\z')
        OR NOT REGEXP_LIKE(postleitzahl,'^[1-9][0-9]{3}\z')
        OR NOT REGEXP_LIKE(plz_zz,'^[0-9]{2}\z')
        OR NOT REGEXP_LIKE(gplz,'^[0-9]{1,4}\z')
        OR LENGTH(ortbez18,CODEUNITS32) NOT BETWEEN 1 AND 18
        OR LENGTH(ortbez27,CODEUNITS32) NOT BETWEEN 1 AND 27
        OR LENGTH(kanton,CODEUNITS32) NOT BETWEEN 1 AND 2
        OR NOT REGEXP_LIKE(sprachcode,'^[0-9]{1,2}\z')
        OR NOT REGEXP_LIKE(sprachcode_abw,'^[0-9]{1,2}\z')
        OR NOT REGEXP_LIKE(briefz_durch,'^[0-9]{1,10}\z')
        OR NOT REGEXP_LIKE(gilt_ab_dat,'^[0-9]{8}\z')
        OR VARCHAR_FORMAT(DATE(SUBSTR(gilt_ab_dat,1,4)||'-'||SUBSTR(gilt_ab_dat,5,2)||'-'||SUBSTR(gilt_ab_dat,7,2)),'YYYYMMDD')<>gilt_ab_dat
        OR NOT REGEXP_LIKE(plz_briefzust,'^[0-9]{6}\z')
        OR (LENGTH(plz_coff)<>1 OR plz_coff NOT IN ('J','N')) OR (plz_coff IS NOT NULL AND plz_typ NOT IN ('10','20')))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R01 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r02 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(onrp,'^[0-9]{1,10}\z')
        OR NOT REGEXP_LIKE(laufnummer,'^[0-9]{1,6}\z')
        OR NOT REGEXP_LIKE(beztyp,'^[0-9]{1,1}\z')
        OR NOT REGEXP_LIKE(sprachcode,'^[0-9]{1,2}\z')
        OR LENGTH(ortbez18,CODEUNITS32) NOT BETWEEN 1 AND 18
        OR LENGTH(ortbez27,CODEUNITS32) NOT BETWEEN 1 AND 27)) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R02 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r03 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(bfsnr,'^[0-9]{1,10}\z')
        OR LENGTH(gemeindename,CODEUNITS32) NOT BETWEEN 1 AND 30
        OR LENGTH(kanton,CODEUNITS32) NOT BETWEEN 1 AND 2
        OR NOT REGEXP_LIKE(agglonr,'^[0-9]{1,5}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R03 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r04 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(strid,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(onrp,'^[0-9]{1,10}\z')
        OR LENGTH(strbezk,CODEUNITS32) NOT BETWEEN 1 AND 35
        OR LENGTH(strbezl,CODEUNITS32) NOT BETWEEN 1 AND 60
        OR LENGTH(strbez2k,CODEUNITS32) NOT BETWEEN 1 AND 35
        OR LENGTH(strbez2l,CODEUNITS32) NOT BETWEEN 1 AND 60
        OR NOT REGEXP_LIKE(str_lok_typ,'^[0-9]{1,2}\z')
        OR NOT REGEXP_LIKE(strbez_spc,'^[0-9]{1,2}\z')
        OR (LENGTH(strbez_coff)<>1 OR strbez_coff NOT IN ('J','N'))
        OR (LENGTH(str_ganzfach)<>1 OR str_ganzfach NOT IN ('J','N'))
        OR NOT REGEXP_LIKE(str_fach_onrp,'^[0-9]{1,10}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R04 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r05 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(strid_alt,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(strid,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(strtyp,'^[0-9]{1,2}\z')
        OR LENGTH(strbezak,CODEUNITS32) NOT BETWEEN 1 AND 35
        OR LENGTH(strbezal,CODEUNITS32) NOT BETWEEN 1 AND 60
        OR LENGTH(strbeza2k,CODEUNITS32) NOT BETWEEN 1 AND 35
        OR LENGTH(strbeza2l,CODEUNITS32) NOT BETWEEN 1 AND 60
        OR NOT REGEXP_LIKE(str_lok_typ,'^[0-9]{1,2}\z')
        OR NOT REGEXP_LIKE(strbez_spc,'^[0-9]{1,2}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R05 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r06 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(hauskey,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(strid,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(hnr,'^[0-9]{1,4}\z')
        OR LENGTH(hnra,CODEUNITS32) NOT BETWEEN 1 AND 6
        OR (LENGTH(hnr_coff)<>1 OR hnr_coff NOT IN ('J','N'))
        OR (LENGTH(ganzfach)<>1 OR ganzfach NOT IN ('J','N'))
        OR NOT REGEXP_LIKE(fach_onrp,'^[0-9]{1,10}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R06 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r07 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(hauskey_alt,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(hauskey,'^[0-9]{1,13}\z')
        OR LENGTH(geb_bez_alt,CODEUNITS32) NOT BETWEEN 1 AND 25
        OR NOT REGEXP_LIKE(gebtyp,'^[0-9]{1,4}\z'))) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R07 source field';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r08 WHERE attempt_id=p_id AND (
        NOT REGEXP_LIKE(hauskey,'^[0-9]{1,13}\z')
        OR NOT REGEXP_LIKE(aplz,'^[0-9]{1,6}\z')
        OR NOT REGEXP_LIKE(bbz_plz,'^[0-9]{1,6}\z')
        OR NOT REGEXP_LIKE(botenbez,'^[0-9]{1,6}\z')
        OR NOT REGEXP_LIKE(etappen_nr,'^[0-9]{1,3}\z')
        OR NOT REGEXP_LIKE(lauf_nr,'^[0-9]{1,6}\z')
        OR LENGTH(ndepot,CODEUNITS32) NOT BETWEEN 1 AND 60)) THEN
        SIGNAL SQLSTATE '75031' SET MESSAGE_TEXT='Invalid R08 source field';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.r00 WHERE attempt_id=p_id AND vdat=header_date AND zcode=header_code) THEN
        SIGNAL SQLSTATE '75013' SET MESSAGE_TEXT='Header does not match the verified manifest';
    END IF;
    SELECT COUNT_BIG(*) INTO n FROM (
        SELECT record_no FROM chaddr.r00 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r01 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r02 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r03 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r04 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r05 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r06 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r07 WHERE attempt_id=p_id
        UNION ALL
        SELECT record_no FROM chaddr.r08 WHERE attempt_id=p_id
    ) rows;
    IF n <> expected_rows THEN
        SIGNAL SQLSTATE '75014' SET MESSAGE_TEXT='Incomplete staging record count';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r01 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r03 p WHERE p.attempt_id=p_id AND c.k_bfsnr=p.k_bfsnr)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Locality references absent municipality';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r01 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.gplz=p.postleitzahl)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown base postcode';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r01 c WHERE c.attempt_id=p_id AND c.k_briefz_durch IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.k_briefz_durch=p.k_onrp AND c.plz_briefzust=p.postal6)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown delivery office';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r01 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.plz_briefzust=p.postal6)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown delivery office postcode';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r02 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.k_onrp=p.k_onrp)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Orphan locality alias';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r04 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.k_onrp=p.k_onrp)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Street references absent locality';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r04 c WHERE c.attempt_id=p_id AND c.k_str_fach_onrp <> 0
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.k_str_fach_onrp=p.k_onrp)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown street PO box office';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r05 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r04 p WHERE p.attempt_id=p_id AND c.k_strid=p.k_strid)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Orphan street alias';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r06 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r04 p WHERE p.attempt_id=p_id AND c.k_strid=p.k_strid)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Building references absent street';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r06 c WHERE c.attempt_id=p_id AND c.k_fach_onrp <> 0
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.k_fach_onrp=p.k_onrp)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown building PO box office';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r07 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r06 p WHERE p.attempt_id=p_id AND c.k_hauskey=p.k_hauskey)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Orphan building alias';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r08 c WHERE c.attempt_id=p_id
        AND NOT EXISTS (SELECT 1 FROM chaddr.r06 p WHERE p.attempt_id=p_id AND c.k_hauskey=p.k_hauskey)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Orphan delivery route';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.r08 c WHERE c.attempt_id=p_id AND BIGINT(c.bbz_plz) <> 0
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND c.bbz_plz=p.postal6)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Unknown delivery district postcode';
    END IF;

    IF EXISTS (SELECT 1 FROM chaddr.route_postcode_difference d WHERE d.attempt_id=p_id
        AND (BIGINT(d.aplz)<>0 OR BIGINT(d.bbz_plz)<>0)
        AND NOT EXISTS (SELECT 1 FROM chaddr.r01 p WHERE p.attempt_id=p_id AND p.postal6=d.aplz)) THEN
        SIGNAL SQLSTATE '75027' SET MESSAGE_TEXT='Unknown route addressing postcode';
    END IF;
    INSERT INTO chaddr.audit VALUES (p_id,'ROUTE_APLZ_DIFFERENT',(
        SELECT COUNT_BIG(*) FROM chaddr.route_postcode_difference
        WHERE attempt_id=p_id AND (BIGINT(aplz)<>0 OR BIGINT(bbz_plz)<>0)));
    INSERT INTO chaddr.audit VALUES (p_id,'UNKNOWN_LOCALITY_ALIAS',(
            SELECT COUNT_BIG(*) FROM chaddr.r02 WHERE attempt_id=p_id AND BIGINT(beztyp)<>2));
    INSERT INTO chaddr.audit VALUES (p_id,'ZERO_AGGLOMERATION',(
            SELECT COUNT_BIG(*) FROM chaddr.r03 WHERE attempt_id=p_id AND k_agglonr=0));
    INSERT INTO chaddr.audit VALUES (p_id,'UNRESOLVED_AGGLOMERATION',(
            SELECT COUNT_BIG(*) FROM chaddr.r03 c WHERE c.attempt_id=p_id AND c.k_agglonr<>0
              AND NOT EXISTS (SELECT 1 FROM chaddr.r03 p WHERE p.attempt_id=p_id AND p.k_bfsnr=c.k_agglonr)));
    INSERT INTO chaddr.audit VALUES (p_id,'HOUSE_DESIGNATION_MISSING',(
            SELECT COUNT_BIG(*) FROM chaddr.r06 WHERE attempt_id=p_id AND hnr IS NULL AND hnra IS NULL));
    INSERT INTO chaddr.audit VALUES (p_id,'HOUSE_SUFFIX_ONLY',(
            SELECT COUNT_BIG(*) FROM chaddr.r06 WHERE attempt_id=p_id AND hnr IS NULL AND hnra IS NOT NULL));
    INSERT INTO chaddr.audit VALUES (p_id,'ROUTE_CODES_ZERO',(
            SELECT COUNT_BIG(*) FROM chaddr.r08 WHERE attempt_id=p_id AND BIGINT(aplz)=0 AND BIGINT(bbz_plz)=0));
    INSERT INTO chaddr.audit VALUES (p_id,'BUILDING_WITHOUT_ROUTE',(
            SELECT COUNT_BIG(*) FROM chaddr.r06 b WHERE b.attempt_id=p_id
              AND NOT EXISTS (SELECT 1 FROM chaddr.r08 r WHERE r.attempt_id=p_id AND r.k_hauskey=b.k_hauskey)));
    INSERT INTO chaddr.audit VALUES (p_id,'UNKNOWN_TERRITORIAL_CODE',(
            SELECT COUNT_BIG(*) FROM (
                SELECT kanton FROM chaddr.r01 WHERE attempt_id=p_id
                UNION ALL SELECT kanton FROM chaddr.r03 WHERE attempt_id=p_id
            ) c WHERE kanton NOT IN ('AG','AI','AR','BE','BL','BS','FR','GE','GL','GR','JU','LU','NE','NW',
                                     'OW','SG','SH','SO','SZ','TG','TI','UR','VD','VS','ZG','ZH','FL','DE')));

    UPDATE chaddr.attempt SET state='PUBLISHED',published_at=CURRENT TIMESTAMP WHERE attempt_id=p_id;
    UPDATE chaddr.publication SET edition_id=p_id,generation=generation+1 WHERE slot=1;
    GET DIAGNOSTICS changed = ROW_COUNT;
    IF changed<>1 OR NOT EXISTS (SELECT 1 FROM chaddr.completed_import WHERE attempt_id=p_id) THEN
        SIGNAL SQLSTATE '75028' SET MESSAGE_TEXT='Incomplete publication transition';
    END IF;
END@

CREATE PROCEDURE chaddr.manage_edition_at(IN p_action VARCHAR(8),IN p_target CHAR(64),IN p_expected CHAR(64),IN p_generation BIGINT)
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
    SET target_id=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=p_target
        AND (import_schema IS NULL OR import_schema BETWEEN 1 AND 8)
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

-- The original CALL still compares the inspected digest. New operators can
-- additionally supply the inspected generation to detect intervening changes.
CREATE OR REPLACE PROCEDURE chaddr.manage_edition(IN p_action VARCHAR(8),IN p_target CHAR(64),IN p_expected CHAR(64))
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    CALL chaddr.manage_edition_at(p_action,p_target,p_expected,NULL);
END@
GRANT EXECUTE ON PROCEDURE chaddr.begin_import TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.record_import_build TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.register_input TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.fail_import TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.publish TO USER chaddrw@
