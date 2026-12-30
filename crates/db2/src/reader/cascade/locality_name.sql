WITH names AS (
    SELECT l.ATTEMPT_ID, l.K_ONRP, n.label, n.priority
    FROM CHADDR.H01 l,
         TABLE(VALUES (l.ORTBEZ27,0),(l.ORTBEZ18,1)) n(label,priority)
    UNION ALL
    SELECT a.ATTEMPT_ID, a.K_ONRP, n.label, n.priority
    FROM CHADDR.H02 a,
         TABLE(VALUES (a.ORTBEZ27,2),(a.ORTBEZ18,3)) n(label,priority)
    WHERE a.BEZTYP='2'
), candidates AS (
    SELECT K_ONRP, label, CASE WHEN UPPER(label,'de_CH')=UPPER(CAST(? AS VARCHAR(512))) THEN 0 ELSE 1 END AS distance,
           priority
    FROM names WHERE ATTEMPT_ID=CAST(? AS BIGINT) AND UPPER(label,'de_CH') LIKE UPPER(CAST(? AS VARCHAR(512))) ESCAPE '!'
), ranked AS (
    SELECT K_ONRP, label, distance,
           ROW_NUMBER() OVER (PARTITION BY K_ONRP ORDER BY distance,priority,label) AS choice
    FROM candidates
)
SELECT TRIM(CHAR(l.K_ONRP)), l.POSTLEITZAHL, l.ORTBEZ27, l.KANTON, l.PLZ_ZZ, r.label
FROM ranked r JOIN CHADDR.H01 l ON l.K_ONRP=r.K_ONRP AND l.ATTEMPT_ID=CAST(? AS BIGINT)
WHERE r.choice=1
  AND 1=(SELECT 1 FROM CHADDR.H04 s
      WHERE s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP
        AND 1=(SELECT 1 FROM CHADDR.H06 b WHERE b.ATTEMPT_ID=s.ATTEMPT_ID AND b.K_STRID=s.K_STRID
               FETCH FIRST 1 ROW ONLY)
      FETCH FIRST 1 ROW ONLY)
ORDER BY r.distance,l.POSTLEITZAHL,l.PLZ_ZZ,l.K_ONRP FETCH FIRST 13 ROWS ONLY
