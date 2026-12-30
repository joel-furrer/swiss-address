-- Cross-row checks that cannot be expressed as simple foreign keys. GPLZ is
-- only the first four digits. Delivery office number and code must agree.
WITH candidate AS (SELECT CAST($1 AS BIGINT) AS id)
SELECT CASE
    WHEN NOT EXISTS (SELECT 1 FROM r00 WHERE attempt_id=id)
      OR NOT EXISTS (SELECT 1 FROM r01 WHERE attempt_id=id)
      OR NOT EXISTS (SELECT 1 FROM r03 WHERE attempt_id=id)
      OR NOT EXISTS (SELECT 1 FROM r04 WHERE attempt_id=id)
      OR NOT EXISTS (SELECT 1 FROM r06 WHERE attempt_id=id)
      OR NOT EXISTS (SELECT 1 FROM r08 WHERE attempt_id=id)
        THEN 'missing'
    WHEN EXISTS (
        SELECT 1 FROM r01 c WHERE c.attempt_id=id AND NOT EXISTS (
            SELECT 1 FROM r01 p WHERE p.attempt_id=id AND p.postleitzahl=c.gplz
        )
    ) THEN 'base'
    WHEN EXISTS (
        SELECT 1 FROM r01 c WHERE c.attempt_id=id AND c.k_briefz_durch IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM r01 p WHERE p.attempt_id=id AND p.k_onrp=c.k_briefz_durch AND p.postal6=c.plz_briefzust
        )
    ) THEN 'delivery'
    WHEN EXISTS (
        SELECT 1 FROM r04 c WHERE c.attempt_id=id AND c.k_str_fach_onrp<>0 AND NOT EXISTS (
            SELECT 1 FROM r01 p WHERE p.attempt_id=id AND p.k_onrp=c.k_str_fach_onrp
        )
    ) THEN 'street'
    WHEN EXISTS (
        SELECT 1 FROM r06 c WHERE c.attempt_id=id AND c.k_fach_onrp<>0 AND NOT EXISTS (
            SELECT 1 FROM r01 p WHERE p.attempt_id=id AND p.k_onrp=c.k_fach_onrp
        )
    ) THEN 'building'
    ELSE 'valid'
END FROM candidate
