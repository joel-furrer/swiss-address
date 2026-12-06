-- Real edition validation also verifies global source positions and enumerations.
-- Numeric projections preserve the lexical fields while comparing documented codes.
CREATE TRIGGER chaddr.publication_checks NO CASCADE BEFORE UPDATE OF state ON chaddr.attempt
    REFERENCING NEW AS n FOR EACH ROW WHEN (n.state='PUBLISHED')
    BEGIN ATOMIC
        IF NOT EXISTS (SELECT 1 FROM (
            SELECT record_no FROM chaddr.r00 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r01 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r02 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r03 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r04 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r05 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r06 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r07 WHERE attempt_id=n.attempt_id
            UNION ALL
            SELECT record_no FROM chaddr.r08 WHERE attempt_id=n.attempt_id
        ) r HAVING COUNT_BIG(DISTINCT r.record_no) = n.expected_rows AND MAX(r.record_no) = n.expected_rows) THEN
            SIGNAL SQLSTATE '75017' SET MESSAGE_TEXT='Repeated, missing or out-of-range source record position';
        END IF;
        IF EXISTS (SELECT 1 FROM chaddr.r01 WHERE attempt_id=n.attempt_id AND
            (BIGINT(plz_typ) NOT IN (10,20,30,40,80) OR BIGINT(sprachcode) NOT BETWEEN 1 AND 4 OR BIGINT(sprachcode_abw) NOT BETWEEN 1 AND 4)) THEN
            SIGNAL SQLSTATE '75018' SET MESSAGE_TEXT='Unsupported R01 source classification or sequence';
        END IF;
        IF EXISTS (SELECT 1 FROM chaddr.r02 WHERE attempt_id=n.attempt_id AND
            (BIGINT(sprachcode) NOT BETWEEN 1 AND 4 OR k_laufnummer NOT BETWEEN 1 AND 999)) THEN
            SIGNAL SQLSTATE '75018' SET MESSAGE_TEXT='Unsupported R02 source classification or sequence';
        END IF;
        IF EXISTS (SELECT 1 FROM chaddr.r04 WHERE attempt_id=n.attempt_id AND
            (BIGINT(str_lok_typ) NOT IN (1,2) OR BIGINT(strbez_spc) NOT BETWEEN 1 AND 4)) THEN
            SIGNAL SQLSTATE '75018' SET MESSAGE_TEXT='Unsupported R04 source classification or sequence';
        END IF;
        IF EXISTS (SELECT 1 FROM chaddr.r05 WHERE attempt_id=n.attempt_id AND
            (BIGINT(strtyp) NOT IN (2,3,4) OR BIGINT(str_lok_typ) NOT IN (1,2) OR BIGINT(strbez_spc) NOT BETWEEN 1 AND 4)) THEN
            SIGNAL SQLSTATE '75018' SET MESSAGE_TEXT='Unsupported R05 source classification or sequence';
        END IF;
        IF EXISTS (SELECT 1 FROM chaddr.r07 WHERE attempt_id=n.attempt_id AND
            (BIGINT(gebtyp) <> 2)) THEN
            SIGNAL SQLSTATE '75018' SET MESSAGE_TEXT='Unsupported R07 source classification or sequence';
        END IF;
    END@
