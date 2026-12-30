WITH names AS (
    SELECT k_onrp, ortbez27 AS label, 0 AS priority FROM r01 WHERE attempt_id = CAST($1 AS BIGINT)
    UNION ALL
    SELECT k_onrp, ortbez18, 1 FROM r01 WHERE attempt_id = CAST($1 AS BIGINT)
    UNION ALL
    SELECT k_onrp, ortbez27, 2 FROM r02 WHERE attempt_id = CAST($1 AS BIGINT) AND beztyp = '2'
    UNION ALL
    SELECT k_onrp, ortbez18, 3 FROM r02 WHERE attempt_id = CAST($1 AS BIGINT) AND beztyp = '2'
), candidates AS (
    SELECT k_onrp, label, priority,
           CASE WHEN UPPER(REPLACE(RTRIM(label), 'ß', 'ss')) = $2 THEN 0 ELSE 1 END AS distance
    FROM names WHERE UPPER(REPLACE(label, 'ß', 'ss')) LIKE $3 ESCAPE '!'
), ranked AS (
    SELECT k_onrp, label, distance,
           ROW_NUMBER() OVER (PARTITION BY k_onrp ORDER BY distance, priority, label) AS choice
    FROM candidates
)
SELECT CAST(l.k_onrp AS TEXT), l.postleitzahl, l.ortbez27, l.kanton, l.plz_zz, r.label
FROM ranked r JOIN r01 l ON l.k_onrp = r.k_onrp AND l.attempt_id = CAST($1 AS BIGINT)
WHERE r.choice = 1 AND EXISTS (
    SELECT 1 FROM r04 s WHERE s.attempt_id = l.attempt_id AND s.k_onrp = l.k_onrp
      AND EXISTS (SELECT 1 FROM r06 b WHERE b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid)
)
ORDER BY r.distance, l.postleitzahl, l.plz_zz, l.k_onrp LIMIT 13
