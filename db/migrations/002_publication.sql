-- Procedures own all changes to the publication pointer and attempt lifecycle.
CREATE PROCEDURE chaddr.begin_import (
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
        SET disposition='PUBLISHED';
    ELSE
        INSERT INTO chaddr.attempt
            (archive_sha256, member_sha256, member_name, effective_date, edition_code, expected_rows, previous_id)
            VALUES (p_archive,p_member,p_name,p_date,p_code,p_rows,previous);
        SET attempt_id_out = BIGINT(IDENTITY_VAL_LOCAL());
        SET disposition='NEW';
    END IF;
END@

CREATE PROCEDURE chaddr.fail_import(IN p_id BIGINT, IN p_reason VARCHAR(512))
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    IF p_reason IS NULL OR LENGTH(TRIM(p_reason))=0 THEN
        SIGNAL SQLSTATE '75011' SET MESSAGE_TEXT='Failure reason is required';
    END IF;
    UPDATE chaddr.attempt SET state='FAILED', diagnostic=p_reason
        WHERE attempt_id=p_id AND state='STAGING';
END@

CREATE PROCEDURE chaddr.publish(IN p_id BIGINT)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE expected_previous BIGINT;
    DECLARE current_edition BIGINT;
    DECLARE expected_rows BIGINT;
    DECLARE stage VARCHAR(12);
    DECLARE n BIGINT;
    DECLARE header_date CHAR(8);
    DECLARE header_code VARCHAR(6);
    -- IMPORT/INSERT holds an incompatible intent-exclusive table lock until
    -- commit. Freeze the nine input tables in fixed order before validation.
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

    IF EXISTS (SELECT 1 FROM chaddr.r08 b
        JOIN chaddr.r06 h ON h.attempt_id=p_id AND h.k_hauskey=b.k_hauskey
        JOIN chaddr.r04 s ON s.attempt_id=p_id AND s.k_strid=h.k_strid
        JOIN chaddr.r01 p ON p.attempt_id=p_id AND p.k_onrp=s.k_onrp
        WHERE b.attempt_id=p_id AND b.aplz<>p.postal6 AND (BIGINT(b.aplz)<>0 OR BIGINT(b.bbz_plz)<>0)) THEN
        SIGNAL SQLSTATE '75015' SET MESSAGE_TEXT='Route postcode conflicts with building locality';
    END IF;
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

    -- Competing publishers serialize only for the pointer comparison and update.
    SELECT edition_id INTO current_edition FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF current_edition IS DISTINCT FROM expected_previous THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Published edition changed during staging';
    END IF;
    UPDATE chaddr.attempt SET state='PUBLISHED', published_at=CURRENT TIMESTAMP WHERE attempt_id=p_id;
    UPDATE chaddr.publication SET edition_id=p_id WHERE slot=1;
END@
GRANT SELECT ON chaddr.attempt TO USER chaddrw@
GRANT SELECT ON chaddr.publication TO USER chaddrw@
GRANT SELECT ON chaddr.audit TO USER chaddrw@
GRANT SELECT ON chaddr.editions TO USER chaddrr, USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.begin_import TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.fail_import TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.publish TO USER chaddrw@
GRANT INSERT, SELECT ON chaddr.r00 TO USER chaddrw@
GRANT SELECT ON chaddr.v00 TO USER chaddrr@
GRANT SELECT ON chaddr.h00 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r01 TO USER chaddrw@
GRANT SELECT ON chaddr.v01 TO USER chaddrr@
GRANT SELECT ON chaddr.h01 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r02 TO USER chaddrw@
GRANT SELECT ON chaddr.v02 TO USER chaddrr@
GRANT SELECT ON chaddr.h02 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r03 TO USER chaddrw@
GRANT SELECT ON chaddr.v03 TO USER chaddrr@
GRANT SELECT ON chaddr.h03 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r04 TO USER chaddrw@
GRANT SELECT ON chaddr.v04 TO USER chaddrr@
GRANT SELECT ON chaddr.h04 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r05 TO USER chaddrw@
GRANT SELECT ON chaddr.v05 TO USER chaddrr@
GRANT SELECT ON chaddr.h05 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r06 TO USER chaddrw@
GRANT SELECT ON chaddr.v06 TO USER chaddrr@
GRANT SELECT ON chaddr.h06 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r07 TO USER chaddrw@
GRANT SELECT ON chaddr.v07 TO USER chaddrr@
GRANT SELECT ON chaddr.h07 TO USER chaddrr@
GRANT INSERT, SELECT ON chaddr.r08 TO USER chaddrw@
GRANT SELECT ON chaddr.v08 TO USER chaddrr@
GRANT SELECT ON chaddr.h08 TO USER chaddrr@
