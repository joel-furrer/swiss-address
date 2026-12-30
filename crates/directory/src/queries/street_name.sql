WITH parent AS MATERIALIZED (
    SELECT s.attempt_id, s.k_strid, s.strbezl, s.strbezk, s.strbez2l, s.strbez2k
    FROM r04 s WHERE s.attempt_id = CAST($1 AS BIGINT) AND s.k_onrp = CAST($2 AS BIGINT)
      AND EXISTS (SELECT 1 FROM r06 b WHERE b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid)
), aliases AS MATERIALIZED (
    SELECT a.k_strid, a.strbezal, a.strbezak, a.strbeza2l, a.strbeza2k
    FROM parent s JOIN r05 a ON a.attempt_id = s.attempt_id AND a.k_strid = s.k_strid
), names AS (
    SELECT k_strid, strbezl AS label, 0 AS priority FROM parent
    UNION ALL SELECT k_strid, strbezk, 1 FROM parent
    UNION ALL SELECT k_strid, strbez2l, 2 FROM parent
    UNION ALL SELECT k_strid, strbez2k, 3 FROM parent
    UNION ALL SELECT k_strid, strbezal, 4 FROM aliases
    UNION ALL SELECT k_strid, strbezak, 5 FROM aliases
    UNION ALL SELECT k_strid, strbeza2l, 6 FROM aliases
    UNION ALL SELECT k_strid, strbeza2k, 7 FROM aliases
), candidates AS (
    SELECT k_strid, label, priority,
           CASE WHEN UPPER(REPLACE(RTRIM(label), 'ß', 'ss')) = $3 THEN 0 ELSE 1 END AS distance
    FROM names WHERE UPPER(REPLACE(label, 'ß', 'ss')) LIKE $4 ESCAPE '!'
), ranked AS (
    SELECT k_strid, label, distance,
           ROW_NUMBER() OVER (PARTITION BY k_strid ORDER BY distance, priority, label) AS choice
    FROM candidates
)
SELECT CAST(s.k_strid AS TEXT), s.strbezl, r.label
FROM ranked r JOIN parent s ON r.k_strid = s.k_strid WHERE r.choice = 1
ORDER BY r.distance, s.strbezl, s.k_strid LIMIT 13
