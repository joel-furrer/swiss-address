-- Historical CHADDRT import predates migration 004. The matching local original
-- and two private stage receipts were independently checked on 2026-12-06.
-- Execute as the migration owner on this VM. Fail closed on any mismatch.
BEGIN ATOMIC
    IF CURRENT SERVER <> 'CHADDRT' OR CURRENT USER <> 'CHADDRM' THEN
        SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Expected CHADDRT migration owner';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.attempt WHERE attempt_id=362 AND state='PUBLISHED'
        AND archive_sha256='4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39'
        AND member_sha256='a07cd5cde3a2f82b697c5934730d4657b8640d129b9093b07949517611adae29'
        AND member_name='Post_Adressdaten20261006.csv' AND effective_date='20261017'
        AND edition_code='155445' AND expected_rows=4094306) THEN
        SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Verified historical import not found';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.input_source WHERE attempt_id=362) THEN
        INSERT INTO chaddr.input_source(attempt_id,source_name,archive_bytes,member_bytes)
            VALUES (362,'Post_Adressdaten-20261006.zip',27985896,150822234);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM chaddr.input_source WHERE attempt_id=362
        AND source_kind='LOCAL_FILE' AND source_name='Post_Adressdaten-20261006.zip'
        AND archive_bytes=27985896 AND member_bytes=150822234) THEN
        SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Input provenance conflicts with the verified receipt';
    END IF;
END@
