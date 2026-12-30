//! Selection and retention. All changes run under the same writer lock as
//! first publication. An older digest cannot become active via replay.
use crate::{Access, Config, Error, Session, ingest, schema, transaction};
use serde_json::{Value, json};

pub(super) struct Selection {
    pub edition: crate::Edition,
    pub attempt: i64,
    pub generation: i64,
}

// Administrative decisions (including the maximum date and prune guards)
// must not rely on a damaged catalogue, even for an inactive edition.
pub(super) fn check_receipts(tx: &mut Session<'_>) -> Result<(), Error> {
    // Generations start at 1 and are allocated in the publication transaction.
    // A missing reselection would otherwise expose the previous edition to prune.
    // Compare each position because SQLite BIGINT also admits fractional values.
    if !tx
        .rows::<1>(
            "SELECT 'gap' FROM (
                 SELECT generation, ROW_NUMBER() OVER (ORDER BY generation) AS expected
                 FROM selections
             ) history WHERE generation<>expected
             UNION ALL
             SELECT 'invalid' FROM editions e
             WHERE NOT EXISTS (SELECT 1 FROM sealed_editions p WHERE p.attempt_id=e.attempt_id)
                OR NOT EXISTS (SELECT 1 FROM selections s WHERE s.attempt_id=e.attempt_id)
                OR NOT EXISTS (
                    SELECT 1 FROM source_audit a WHERE a.attempt_id=e.attempt_id
                    GROUP BY a.attempt_id HAVING COUNT(*)=9
                    AND SUM(CASE WHEN a.rule='ROUTE_APLZ_DIFFERENT' THEN 1 ELSE 0 END)=1
                )
                OR NOT EXISTS (
                    SELECT 1 FROM fingerprints f WHERE f.attempt_id=e.attempt_id
                    GROUP BY f.attempt_id HAVING COUNT(*)=9 AND SUM(f.records)=e.expected_rows
                )
             LIMIT 1",
            &[],
            1,
        )?
        .is_empty()
    {
        return Err(Error::Integrity(
            "incomplete catalogue or inconsistent publication receipts",
        ));
    }
    Ok(())
}

pub(super) fn current(tx: &mut Session<'_>) -> Result<Option<Selection>, Error> {
    let Some([generation, digest, effective_date, code, records, attempt]) = tx
        .rows(
            "SELECT CAST(s.generation AS TEXT), COALESCE(e.archive_sha256,''),
                    COALESCE(e.effective_date,''), COALESCE(e.edition_code,''),
                    COALESCE(CAST(e.expected_rows AS TEXT),''), CAST(s.attempt_id AS TEXT)
             FROM (SELECT generation, attempt_id FROM selections ORDER BY generation DESC LIMIT 1) s
             LEFT JOIN directory_index e ON e.attempt_id=s.attempt_id",
            &[],
            1,
        )?
        .pop()
    else {
        return Ok(None);
    };
    if digest.is_empty() {
        return Err(Error::Integrity("invalid publication history"));
    }
    Ok(Some(Selection {
        edition: crate::Edition {
            id: digest,
            effective_date,
            code,
            records: records.parse().map_err(|_| Error::Invalid)?,
        },
        attempt: attempt.parse().map_err(|_| Error::Invalid)?,
        generation: generation.parse().map_err(|_| Error::Invalid)?,
    }))
}

pub(super) fn select(tx: &mut Session<'_>, attempt: i64, digest: &str) -> Result<(), Error> {
    if tx.execute("INSERT INTO selections(generation,attempt_id) SELECT COALESCE(MAX(generation),0)+1,CAST($1 AS BIGINT) FROM selections", &[attempt.to_string()])? != 1
        || current(tx)?.is_none_or(|s|s.edition.id!=digest) {return Err(Error::Integrity("incomplete publication"));}
    Ok(())
}

fn guard(tx: &mut Session<'_>, expected: &str, generation: Option<i64>) -> Result<(), Error> {
    if !current(tx)?
        .is_some_and(|v| v.edition.id == expected && generation.is_none_or(|g| g == v.generation))
    {
        return Err(Error::Conflict);
    }
    Ok(())
}

pub fn list(config: &Config, after: i64) -> Result<Value, Error> {
    transaction(config, Access::Read, |tx| {
        let active = current(tx)?;
        let mut rows=tx.rows::<11>(
            "SELECT CAST(e.attempt_id AS TEXT),archive_sha256,effective_date,edition_code,CAST(expected_rows AS TEXT),
             CAST(retired AS TEXT),source_name,importer_version,CAST(a.occurrences AS TEXT),imported_at,CAST(schema_version AS TEXT)
             FROM sealed_editions e JOIN source_audit a ON e.attempt_id=a.attempt_id AND a.rule='ROUTE_APLZ_DIFFERENT'
             WHERE e.attempt_id>CAST($1 AS BIGINT) ORDER BY e.attempt_id LIMIT 101",&[after.to_string()],101)?;
        let more = rows.len() > 100;
        rows.truncate(100);
        let editions:Vec<_>=rows.into_iter().map(|[id,digest,date,code,count,retired,source,version,differences,time,schema]|{
            json!({"attempt":id,"sha256":digest,"effective_date":date,"edition_code":code,"record_count":count,
                "state":if retired=="1" {"RETIRED"} else {"PUBLISHED"},"source_name":source,
                "importer_version":version,"schema_version":schema,"route_aplz_different":differences,"created_at":time,
                "active":if active.as_ref().is_some_and(|v|v.edition.id==digest) {"yes"} else {"no"}})
        }).collect();
        Ok(json!({"editions":editions,"more":more,"generation":active.map_or(0,|v|v.generation)}))
    })
}

pub(super) fn checked(tx: &mut Session<'_>, target: &str) -> Result<i64, Error> {
    let [id] = tx
        .rows(
            "SELECT CAST(attempt_id AS TEXT) FROM directory_index WHERE archive_sha256=$1",
            &[target.to_owned()],
            1,
        )?
        .pop()
        .ok_or(Error::Edition)?;
    let id = id.parse().map_err(|_| Error::Invalid)?;
    ingest::verify_stored(tx, id, None)?;
    schema::validate(tx, id)?;
    Ok(id)
}

pub fn verify(config: &Config, target: &str) -> Result<(), Error> {
    transaction(config, Access::Verify, |tx| checked(tx, target).map(|_| ()))
}

pub fn activate(
    config: &Config,
    target: &str,
    expected: &str,
    generation: Option<i64>,
) -> Result<(), Error> {
    transaction(config, Access::Write, |tx| {
        guard(tx, expected, generation)?;
        let id = checked(tx, target)?;
        if target != expected {
            select(tx, id, target)?;
        }
        Ok(())
    })
}

pub fn prune(
    config: &Config,
    target: &str,
    expected: Option<&str>,
    generation: Option<i64>,
) -> Result<Value, Error> {
    transaction(
        config,
        if expected.is_some() {
            Access::Write
        } else {
            Access::Read
        },
        |tx| {
            let [id,mut disposition] = tx.rows(
            "SELECT CAST(attempt_id AS TEXT), CASE WHEN retired=1 THEN 'RETIRED'
             WHEN attempt_id=(SELECT attempt_id FROM selections ORDER BY generation DESC LIMIT 1) THEN 'ACTIVE'
             WHEN attempt_id=(SELECT attempt_id FROM selections ORDER BY generation DESC LIMIT 1 OFFSET 1) THEN 'PREVIOUS'
             ELSE 'ELIGIBLE' END FROM editions WHERE archive_sha256=$1",&[target.to_owned()],1)?.pop().ok_or(Error::Edition)?;
            if let Some(expected) = expected {
                guard(tx, expected, generation)?;
                match disposition.as_str() {
                    "ELIGIBLE" => {
                        for tag in (0..9).rev() {
                            tx.execute(
                                &format!(
                                    "DELETE FROM r{tag:02} WHERE attempt_id=CAST($1 AS BIGINT)"
                                ),
                                std::slice::from_ref(&id),
                            )?;
                        }
                        if tx.execute(
                            "UPDATE editions SET retired=1 WHERE attempt_id=CAST($1 AS BIGINT)",
                            &[id],
                        )? != 1
                        {
                            return Err(Error::Invalid);
                        }
                        disposition = "RETIRED".into();
                    }
                    "RETIRED" => (),
                    _ => {
                        return Err(Error::Integrity(
                            "active and previous editions are protected",
                        ));
                    }
                }
            }
            Ok(json!({"sha256":target,"status":disposition}))
        },
    )
}
