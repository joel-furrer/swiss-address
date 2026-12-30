SELECT CAST(b.k_hauskey AS TEXT), l.postleitzahl, l.ortbez27, s.strbezl,
       COALESCE(b.hnr, '') || COALESCE(b.hnra, ''), l.kanton
FROM r01 l JOIN r04 s ON s.attempt_id = l.attempt_id AND s.k_onrp = l.k_onrp
JOIN r06 b ON b.attempt_id = s.attempt_id AND b.k_strid = s.k_strid
WHERE l.attempt_id = CAST($1 AS BIGINT) AND l.k_onrp = CAST($2 AS BIGINT)
