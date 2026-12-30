SELECT CAST(l.k_onrp AS TEXT), l.postleitzahl, l.ortbez27, l.kanton, l.plz_zz, l.ortbez27
FROM r01 l
WHERE l.attempt_id = CAST($1 AS BIGINT) AND l.postleitzahl LIKE $2
  AND EXISTS (
      SELECT 1 FROM r04 s WHERE s.attempt_id = l.attempt_id AND s.k_onrp = l.k_onrp
        AND EXISTS (SELECT 1 FROM r06 b WHERE b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid)
  )
ORDER BY l.postleitzahl, l.plz_zz, l.k_onrp LIMIT 13
