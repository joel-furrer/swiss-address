-- Earlier editions carry independently verified digest and member metadata.
-- Record acquisition facts only when an actual archive or receipt supplies them.
CREATE TABLE chaddr.input_source (
    attempt_id BIGINT NOT NULL PRIMARY KEY REFERENCES chaddr.attempt,
    source_kind VARCHAR(16) NOT NULL DEFAULT 'LOCAL_FILE' CHECK (source_kind='LOCAL_FILE'),
    source_name VARCHAR(1024) NOT NULL CHECK (LENGTH(TRIM(source_name))>0 AND LOCATE('/',source_name)=0),
    archive_bytes BIGINT NOT NULL CHECK (archive_bytes BETWEEN 1 AND 67108864),
    member_bytes BIGINT NOT NULL CHECK (member_bytes BETWEEN 1 AND 536870912)
)@
CREATE PROCEDURE chaddr.register_input (
    IN p_id BIGINT, IN p_archive CHAR(64), IN p_member CHAR(64), IN p_source VARCHAR(1024),
    IN p_archive_bytes BIGINT, IN p_member_bytes BIGINT
)
LANGUAGE SQL MODIFIES SQL DATA
BEGIN
    DECLARE current_state VARCHAR(12);
    SELECT state INTO current_state FROM chaddr.attempt
        WHERE attempt_id=p_id AND archive_sha256=p_archive AND member_sha256=p_member
        WITH RS USE AND KEEP UPDATE LOCKS;
    IF current_state IS NULL THEN
        SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Attempt or input digests do not match';
    END IF;
    IF EXISTS (SELECT 1 FROM chaddr.input_source WHERE attempt_id=p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM chaddr.input_source
            WHERE attempt_id=p_id AND source_name=p_source
              AND archive_bytes=p_archive_bytes AND member_bytes=p_member_bytes) THEN
            SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Recorded input provenance differs';
        END IF;
    ELSE
        IF current_state <> 'STAGING' THEN
            SIGNAL SQLSTATE '75019' SET MESSAGE_TEXT='Missing input metadata for a closed attempt';
        END IF;
        INSERT INTO chaddr.input_source(attempt_id,source_name,archive_bytes,member_bytes)
            VALUES (p_id,p_source,p_archive_bytes,p_member_bytes);
    END IF;
END@
GRANT SELECT ON chaddr.input_source TO USER chaddrw@
GRANT EXECUTE ON PROCEDURE chaddr.register_input TO USER chaddrw@
