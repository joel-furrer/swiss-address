SELECT CAST(b.k_hauskey AS TEXT), COALESCE(b.hnr, '') || COALESCE(b.hnra, '')
FROM r04 s JOIN r06 b ON b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid
WHERE s.attempt_id = CAST($1 AS BIGINT) AND s.k_onrp = CAST($2 AS BIGINT)
  AND s.k_strid = CAST($3 AS BIGINT)
  AND UPPER(REPLACE(COALESCE(b.hnr, '') || COALESCE(b.hnra, ''), 'ß', 'ss')) LIKE $4 ESCAPE '!'
  AND ($5 = '0' OR (b.hnr IS NULL AND b.hnra IS NULL))
ORDER BY CAST(b.hnr AS INTEGER) NULLS LAST, UPPER(REPLACE(COALESCE(b.hnra, ''), 'ß', 'ss')), b.k_hauskey LIMIT 13
