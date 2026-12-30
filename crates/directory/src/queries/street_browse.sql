SELECT CAST(s.k_strid AS TEXT), s.strbezl, s.strbezl
FROM r04 s
WHERE s.attempt_id = CAST($1 AS BIGINT) AND s.k_onrp = CAST($2 AS BIGINT)
  AND EXISTS (SELECT 1 FROM r06 b WHERE b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid)
ORDER BY s.strbezl, s.k_strid LIMIT 13
