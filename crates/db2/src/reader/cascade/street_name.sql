WITH parent AS (
    SELECT s.* FROM CHADDR.H04 s WHERE s.ATTEMPT_ID=CAST(? AS BIGINT) AND s.K_ONRP=CAST(? AS BIGINT)
      AND EXISTS (SELECT 1 FROM CHADDR.H06 b WHERE b.ATTEMPT_ID=s.ATTEMPT_ID AND b.K_STRID=s.K_STRID)
), names AS (
    SELECT s.K_STRID, s.STRBEZL, n.label, n.priority
    FROM parent s, TABLE(VALUES (s.STRBEZL,0),(s.STRBEZK,1),(s.STRBEZ2L,2),(s.STRBEZ2K,3)) n(label,priority)
    UNION ALL
    SELECT s.K_STRID, s.STRBEZL, n.label, n.priority
    FROM parent s JOIN CHADDR.H05 a ON a.ATTEMPT_ID=s.ATTEMPT_ID AND a.K_STRID=s.K_STRID,
         TABLE(VALUES (a.STRBEZAL,4),(a.STRBEZAK,5),(a.STRBEZA2L,6),(a.STRBEZA2K,7)) n(label,priority)
), candidates AS (
    SELECT K_STRID, STRBEZL, label, priority,
           CASE WHEN UPPER(label,'de_CH')=UPPER(CAST(? AS VARCHAR(512))) THEN 0 ELSE 1 END AS distance
    FROM names WHERE UPPER(label,'de_CH') LIKE UPPER(CAST(? AS VARCHAR(512))) ESCAPE '!'
), ranked AS (
    SELECT K_STRID, STRBEZL, label, distance,
           ROW_NUMBER() OVER (PARTITION BY K_STRID ORDER BY distance,priority,label) AS choice
    FROM candidates
)
SELECT TRIM(CHAR(K_STRID)), STRBEZL, label FROM ranked WHERE choice=1
ORDER BY distance,STRBEZL,K_STRID FETCH FIRST 13 ROWS ONLY
