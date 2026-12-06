-- All keys are edition-scoped. Keep the original spelling of the source fields.
CREATE TABLE chaddr.attempt (
    attempt_id BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    archive_sha256 CHAR(64) NOT NULL,
    member_sha256 CHAR(64) NOT NULL,
    member_name VARCHAR(256) NOT NULL,
    effective_date CHAR(8) NOT NULL,
    edition_code VARCHAR(6) NOT NULL,
    expected_rows BIGINT NOT NULL CHECK (expected_rows > 0),
    previous_id BIGINT REFERENCES chaddr.attempt,
    state VARCHAR(12) NOT NULL DEFAULT 'STAGING' CHECK (state IN ('STAGING','PUBLISHED','FAILED')),
    diagnostic VARCHAR(512),
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP,
    published_at TIMESTAMP,
    published_digest CHAR(64) GENERATED ALWAYS AS (CASE WHEN state = 'PUBLISHED' THEN archive_sha256 END)
)@
CREATE UNIQUE INDEX chaddr.one_publication_per_digest ON chaddr.attempt(published_digest) EXCLUDE NULL KEYS@
CREATE INDEX chaddr.by_digest ON chaddr.attempt(archive_sha256, state)@
CREATE TABLE chaddr.publication (
    slot SMALLINT NOT NULL PRIMARY KEY CHECK (slot = 1),
    edition_id BIGINT REFERENCES chaddr.attempt
)@
INSERT INTO chaddr.publication VALUES (1,NULL)@
CREATE TABLE chaddr.audit (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    rule VARCHAR(48) NOT NULL,
    occurrences BIGINT NOT NULL CHECK (occurrences >= 0),
    PRIMARY KEY(attempt_id, rule)
)@

CREATE TABLE chaddr.r00 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no = 1),
    VDAT VARCHAR(8) NOT NULL,
    ZCODE VARCHAR(6) NOT NULL,
    PRIMARY KEY (attempt_id)
)@

CREATE TABLE chaddr.r01 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    ONRP VARCHAR(10) NOT NULL,
    BFSNR VARCHAR(10) NOT NULL,
    PLZ_TYP VARCHAR(2) NOT NULL,
    POSTLEITZAHL VARCHAR(4) NOT NULL,
    PLZ_ZZ VARCHAR(8) NOT NULL,
    GPLZ VARCHAR(4) NOT NULL,
    ORTBEZ18 VARCHAR(72) NOT NULL,
    ORTBEZ27 VARCHAR(108) NOT NULL,
    KANTON VARCHAR(8) NOT NULL,
    SPRACHCODE VARCHAR(2) NOT NULL,
    SPRACHCODE_ABW VARCHAR(2),
    BRIEFZ_DURCH VARCHAR(10),
    GILT_AB_DAT VARCHAR(8) NOT NULL,
    PLZ_BRIEFZUST VARCHAR(6) NOT NULL,
    PLZ_COFF VARCHAR(4),
    K_ONRP BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(ONRP)),
    K_BFSNR BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(BFSNR)),
    K_BRIEFZ_DURCH BIGINT GENERATED ALWAYS AS (BIGINT(BRIEFZ_DURCH)),
    PRIMARY KEY (attempt_id, K_ONRP),
    UNIQUE (attempt_id, POSTLEITZAHL, PLZ_ZZ),
    POSTAL6 VARCHAR(12) GENERATED ALWAYS AS (POSTLEITZAHL || PLZ_ZZ)
)@

CREATE TABLE chaddr.r02 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    ONRP VARCHAR(10) NOT NULL,
    LAUFNUMMER VARCHAR(6) NOT NULL,
    BEZTYP VARCHAR(1) NOT NULL,
    SPRACHCODE VARCHAR(2) NOT NULL,
    ORTBEZ18 VARCHAR(72) NOT NULL,
    ORTBEZ27 VARCHAR(108) NOT NULL,
    K_ONRP BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(ONRP)),
    K_LAUFNUMMER BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(LAUFNUMMER)),
    PRIMARY KEY (attempt_id, K_ONRP, K_LAUFNUMMER)
)@

CREATE TABLE chaddr.r03 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    BFSNR VARCHAR(10) NOT NULL,
    GEMEINDENAME VARCHAR(120) NOT NULL,
    KANTON VARCHAR(8) NOT NULL,
    AGGLONR VARCHAR(5),
    K_BFSNR BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(BFSNR)),
    K_AGGLONR BIGINT GENERATED ALWAYS AS (BIGINT(AGGLONR)),
    PRIMARY KEY (attempt_id, K_BFSNR)
)@

CREATE TABLE chaddr.r04 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    STRID VARCHAR(13) NOT NULL,
    ONRP VARCHAR(10) NOT NULL,
    STRBEZK VARCHAR(140) NOT NULL,
    STRBEZL VARCHAR(240) NOT NULL,
    STRBEZ2K VARCHAR(140) NOT NULL,
    STRBEZ2L VARCHAR(240) NOT NULL,
    STR_LOK_TYP VARCHAR(2) NOT NULL,
    STRBEZ_SPC VARCHAR(2) NOT NULL,
    STRBEZ_COFF VARCHAR(4) NOT NULL,
    STR_GANZFACH VARCHAR(4),
    STR_FACH_ONRP VARCHAR(10),
    K_STRID BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(STRID)),
    K_ONRP BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(ONRP)),
    K_STR_FACH_ONRP BIGINT GENERATED ALWAYS AS (BIGINT(STR_FACH_ONRP)),
    PRIMARY KEY (attempt_id, K_STRID)
)@

CREATE TABLE chaddr.r05 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    STRID_ALT VARCHAR(13) NOT NULL,
    STRID VARCHAR(13) NOT NULL,
    STRTYP VARCHAR(2) NOT NULL,
    STRBEZAK VARCHAR(140) NOT NULL,
    STRBEZAL VARCHAR(240) NOT NULL,
    STRBEZA2K VARCHAR(140) NOT NULL,
    STRBEZA2L VARCHAR(240) NOT NULL,
    STR_LOK_TYP VARCHAR(2) NOT NULL,
    STRBEZ_SPC VARCHAR(2) NOT NULL,
    K_STRID_ALT BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(STRID_ALT)),
    K_STRID BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(STRID)),
    PRIMARY KEY (attempt_id, K_STRID_ALT)
)@

CREATE TABLE chaddr.r06 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    HAUSKEY VARCHAR(13) NOT NULL,
    STRID VARCHAR(13) NOT NULL,
    HNR VARCHAR(4),
    HNRA VARCHAR(24),
    HNR_COFF VARCHAR(4) NOT NULL,
    GANZFACH VARCHAR(4),
    FACH_ONRP VARCHAR(10),
    K_HAUSKEY BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(HAUSKEY)),
    K_STRID BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(STRID)),
    K_FACH_ONRP BIGINT GENERATED ALWAYS AS (BIGINT(FACH_ONRP)),
    PRIMARY KEY (attempt_id, K_HAUSKEY)
)@

CREATE TABLE chaddr.r07 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    HAUSKEY_ALT VARCHAR(13) NOT NULL,
    HAUSKEY VARCHAR(13) NOT NULL,
    GEB_BEZ_ALT VARCHAR(100) NOT NULL,
    GEBTYP VARCHAR(4) NOT NULL,
    K_HAUSKEY_ALT BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(HAUSKEY_ALT)),
    K_HAUSKEY BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(HAUSKEY)),
    PRIMARY KEY (attempt_id, K_HAUSKEY_ALT)
)@

CREATE TABLE chaddr.r08 (
    attempt_id BIGINT NOT NULL REFERENCES chaddr.attempt,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    HAUSKEY VARCHAR(13) NOT NULL,
    APLZ VARCHAR(6) NOT NULL,
    BBZ_PLZ VARCHAR(6) NOT NULL,
    BOTENBEZ VARCHAR(6) NOT NULL,
    ETAPPEN_NR VARCHAR(3) NOT NULL,
    LAUF_NR VARCHAR(6) NOT NULL,
    NDEPOT VARCHAR(240),
    K_HAUSKEY BIGINT NOT NULL GENERATED ALWAYS AS (BIGINT(HAUSKEY)),
    PRIMARY KEY (attempt_id, K_HAUSKEY)
)@
CREATE INDEX chaddr.i01_lookup ON chaddr.r01(attempt_id, postal6)@
CREATE INDEX chaddr.i04_lookup ON chaddr.r04(attempt_id, k_onrp, STRBEZL)@
CREATE INDEX chaddr.i05_lookup ON chaddr.r05(attempt_id, k_strid, STRBEZAL)@
CREATE INDEX chaddr.i06_lookup ON chaddr.r06(attempt_id, k_strid, HNR, HNRA)@
CREATE INDEX chaddr.i07_lookup ON chaddr.r07(attempt_id, k_hauskey)@

-- Writers can insert into staging only. Publication takes table share locks
-- before its validation, preventing a race with these trigger checks.
CREATE TRIGGER chaddr.open_00 NO CASCADE BEFORE INSERT ON chaddr.r00
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_01 NO CASCADE BEFORE INSERT ON chaddr.r01
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_02 NO CASCADE BEFORE INSERT ON chaddr.r02
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_03 NO CASCADE BEFORE INSERT ON chaddr.r03
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_04 NO CASCADE BEFORE INSERT ON chaddr.r04
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_05 NO CASCADE BEFORE INSERT ON chaddr.r05
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_06 NO CASCADE BEFORE INSERT ON chaddr.r06
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_07 NO CASCADE BEFORE INSERT ON chaddr.r07
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@
CREATE TRIGGER chaddr.open_08 NO CASCADE BEFORE INSERT ON chaddr.r08
    REFERENCING NEW AS n FOR EACH ROW
    BEGIN ATOMIC
        DECLARE stage VARCHAR(12);
        SET stage = (SELECT state FROM chaddr.attempt WHERE attempt_id=n.attempt_id);
        IF stage IS NULL OR stage <> 'STAGING' THEN
            SIGNAL SQLSTATE '75003' SET MESSAGE_TEXT='Attempt is closed to input';
        END IF;
    END@

CREATE VIEW chaddr.editions AS
SELECT a.attempt_id, a.archive_sha256, a.member_sha256, a.member_name, a.effective_date,
       a.edition_code, a.expected_rows,
       SMALLINT(CASE WHEN p.edition_id=a.attempt_id THEN 1 ELSE 0 END) AS is_current
FROM chaddr.attempt a CROSS JOIN chaddr.publication p WHERE a.state='PUBLISHED'@
CREATE VIEW chaddr.h00 AS SELECT r.* FROM chaddr.r00 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v00 AS SELECT r.* FROM chaddr.r00 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h01 AS SELECT r.* FROM chaddr.r01 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v01 AS SELECT r.* FROM chaddr.r01 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h02 AS SELECT r.* FROM chaddr.r02 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v02 AS SELECT r.* FROM chaddr.r02 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h03 AS SELECT r.* FROM chaddr.r03 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v03 AS SELECT r.* FROM chaddr.r03 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h04 AS SELECT r.* FROM chaddr.r04 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v04 AS SELECT r.* FROM chaddr.r04 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h05 AS SELECT r.* FROM chaddr.r05 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v05 AS SELECT r.* FROM chaddr.r05 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h06 AS SELECT r.* FROM chaddr.r06 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v06 AS SELECT r.* FROM chaddr.r06 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h07 AS SELECT r.* FROM chaddr.r07 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v07 AS SELECT r.* FROM chaddr.r07 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
CREATE VIEW chaddr.h08 AS SELECT r.* FROM chaddr.r08 r
    JOIN chaddr.attempt a ON a.attempt_id=r.attempt_id AND a.state='PUBLISHED'@
CREATE VIEW chaddr.v08 AS SELECT r.* FROM chaddr.r08 r
    JOIN chaddr.publication p ON p.edition_id=r.attempt_id@
