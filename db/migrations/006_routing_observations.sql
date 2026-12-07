-- Swiss Post sections 2.3.9 and 3.1 distinguish routing attributes from the
-- street locality. Expose source positions only to operators investigating a load.
CREATE VIEW chaddr.route_postcode_difference AS
SELECT b.attempt_id,b.record_no,b.hauskey,b.aplz,b.bbz_plz,p.postal6 AS locality_postal6
FROM chaddr.r08 b
JOIN chaddr.r06 h ON h.attempt_id=b.attempt_id AND h.k_hauskey=b.k_hauskey
JOIN chaddr.r04 s ON s.attempt_id=b.attempt_id AND s.k_strid=h.k_strid
JOIN chaddr.r01 p ON p.attempt_id=b.attempt_id AND p.k_onrp=s.k_onrp
WHERE b.aplz<>p.postal6@
GRANT SELECT ON chaddr.route_postcode_difference TO USER chaddrw@

-- Editions published under the earlier, stricter rule contain no non-sentinel
-- differences. Recalculate from retained rows and leave retired evidence alone.
INSERT INTO chaddr.audit(attempt_id,rule,occurrences)
SELECT a.attempt_id,'ROUTE_APLZ_DIFFERENT',(
    SELECT COUNT_BIG(*) FROM chaddr.route_postcode_difference d
    WHERE d.attempt_id=a.attempt_id AND (BIGINT(d.aplz)<>0 OR BIGINT(d.bbz_plz)<>0))
FROM chaddr.attempt a WHERE a.state='PUBLISHED' AND a.retired_at IS NULL@

CREATE OR REPLACE PROCEDURE chaddr.publish(IN p_id BIGINT)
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

    -- Competing publishers serialize only for the pointer comparison and update.
    SELECT edition_id INTO current_edition FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF current_edition IS DISTINCT FROM expected_previous THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Published edition changed during staging';
    END IF;
    UPDATE chaddr.attempt SET state='PUBLISHED', published_at=CURRENT TIMESTAMP WHERE attempt_id=p_id;
    UPDATE chaddr.publication SET edition_id=p_id WHERE slot=1;
END@
GRANT EXECUTE ON PROCEDURE chaddr.publish TO USER chaddrw@

CREATE OR REPLACE PROCEDURE chaddr.record_import_build(IN p_id BIGINT, IN p_version VARCHAR(32), IN p_schema INTEGER)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    IF p_version IS NULL OR LENGTH(TRIM(p_version))=0 OR p_schema IS NULL OR p_schema<>6 OR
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
    IF SESSION_USER<>'CHADDRM' OR (SELECT MAX(version) FROM chaddr.schema_migration)<>6 THEN
        SIGNAL SQLSTATE '75021' SET MESSAGE_TEXT='Expected migration owner and compatible schema';
    END IF;
    SELECT edition_id INTO active_id FROM chaddr.publication WHERE slot=1 WITH RS USE AND KEEP EXCLUSIVE LOCKS;
    IF p_expected IS NULL OR NOT EXISTS (SELECT 1 FROM chaddr.attempt
                WHERE attempt_id=active_id AND archive_sha256=p_expected) THEN
        SIGNAL SQLSTATE '75016' SET MESSAGE_TEXT='Active digest differs from expected';
    END IF;
    SET target_id=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=p_target
        AND (import_schema IS NULL OR import_schema BETWEEN 1 AND 6)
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
