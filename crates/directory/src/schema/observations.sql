-- Compare APLZ with the street locality, never with the delivery district.
-- Paired zeros are the observed routing exception. Zero APLZ on its own
-- still needs to resolve. An unrecognised agglomeration is an observation.
WITH routes AS (
    SELECT
        count(*) FILTER (WHERE CAST(r.bbz_plz AS BIGINT)<>0 AND d.postal6 IS NULL) AS unknown_district,
        count(*) FILTER (WHERE r.aplz<>l.postal6 AND
            (CAST(r.aplz AS BIGINT)<>0 OR CAST(r.bbz_plz AS BIGINT)<>0) AND NOT EXISTS (
                SELECT 1 FROM r01 p WHERE p.attempt_id=r.attempt_id AND p.postal6=r.aplz
            )) AS unknown_route,
        count(*) FILTER (WHERE r.aplz<>l.postal6 AND
            (CAST(r.aplz AS BIGINT)<>0 OR CAST(r.bbz_plz AS BIGINT)<>0)) AS different,
        count(*) FILTER (WHERE CAST(r.aplz AS BIGINT)=0 AND CAST(r.bbz_plz AS BIGINT)=0) AS paired_zero,
        count(*) FILTER (WHERE b.hnr IS NULL AND b.hnra IS NULL) AS missing,
        count(*) FILTER (WHERE b.hnr IS NULL AND b.hnra IS NOT NULL) AS suffix_only,
        count(*) FILTER (WHERE r.k_hauskey IS NULL) AS unrouted
    FROM r06 b
    JOIN r04 s ON s.attempt_id=b.attempt_id AND s.k_strid=b.k_strid
    JOIN r01 l ON l.attempt_id=s.attempt_id AND l.k_onrp=s.k_onrp
    LEFT JOIN r08 r ON r.attempt_id=b.attempt_id AND r.k_hauskey=b.k_hauskey
    LEFT JOIN r01 d ON d.attempt_id=r.attempt_id AND d.postal6=r.bbz_plz
    WHERE b.attempt_id=CAST($1 AS BIGINT)
), municipalities AS (
    SELECT
        count(*) FILTER (WHERE c.k_agglonr=0) AS no_centre,
        count(*) FILTER (WHERE c.k_agglonr<>0 AND NOT EXISTS (
            SELECT 1 FROM r03 p WHERE p.attempt_id=c.attempt_id AND p.k_bfsnr=c.k_agglonr
        )) AS unresolved
    FROM r03 c WHERE c.attempt_id=CAST($1 AS BIGINT)
), territories AS (
    SELECT kanton FROM r01 WHERE attempt_id=CAST($1 AS BIGINT)
    UNION ALL
    SELECT kanton FROM r03 WHERE attempt_id=CAST($1 AS BIGINT)
)
SELECT CAST(unknown_district AS TEXT), CAST(unknown_route AS TEXT),
       CAST(different AS TEXT), CAST(paired_zero AS TEXT),
       CAST(missing AS TEXT), CAST(suffix_only AS TEXT), CAST(unrouted AS TEXT),
       CAST(no_centre AS TEXT), CAST(unresolved AS TEXT),
       CAST((SELECT count(*) FROM r02 WHERE attempt_id=CAST($1 AS BIGINT) AND beztyp<>'2') AS TEXT),
       CAST((SELECT count(*) FROM territories WHERE kanton NOT IN (
           'AG','AI','AR','BE','BL','BS','FR','GE','GL','GR','JU','LU','NE','NW',
           'OW','SG','SH','SO','SZ','TG','TI','UR','VD','VS','ZG','ZH','FL','DE'
       )) AS TEXT)
FROM routes CROSS JOIN municipalities
