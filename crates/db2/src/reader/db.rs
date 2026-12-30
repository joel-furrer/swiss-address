use odbc_api::{Cursor, IntoParameter};
use serde::Serialize;
use swiss_address_protocol::response::{Address, Edition as EditionInfo, Matches, Outcome};

use super::{Filters, ReadError};

/// These queries select fixed-width source columns. A truncation is a server fault.
pub(crate) fn query<const N: usize>(
    db: &super::ReadSession<'_>,
    statement: &str,
    parameters: &[String],
    limit: usize,
) -> Result<Vec<[String; N]>, ReadError> {
    let parameters: Vec<_> = parameters
        .iter()
        .map(|p| p.as_str().into_parameter())
        .collect();
    let mut cursor = db
        .connection
        .execute(statement, parameters.as_slice(), Some(db.query_seconds))?
        .ok_or(ReadError::Result)?;
    let mut rows = Vec::new();
    while let Some(mut row) = cursor.next_row()? {
        if rows.len() == limit {
            return Err(ReadError::Result);
        }
        let mut values = std::array::from_fn(|_| String::new());
        for (index, value) in values.iter_mut().enumerate() {
            let mut column = crate::text_output::<1024>();
            row.get_data(index as u16 + 1, &mut column)?;
            if !column.is_complete() {
                return Err(ReadError::TextLength);
            }
            *value = std::str::from_utf8(column.as_bytes().ok_or(ReadError::Result)?)
                .map_err(|_| ReadError::Result)?
                .to_owned();
        }
        rows.push(values);
    }
    Ok(rows)
}

pub fn verify_server(
    db: &super::ReadSession<'_>,
    expected: &str,
    reader: &str,
) -> Result<(), ReadError> {
    let row = query::<2>(db, "VALUES(CURRENT SERVER,SESSION_USER)", &[], 1)?
        .pop()
        .ok_or(ReadError::Result)?;
    if row[0].trim_end() != expected || row[1].trim_end() != reader {
        return Err(ReadError::Result);
    }
    Ok(())
}

/// Request RR for the ordered ledger. Qualify range-lock retention on Db2 through
/// the dependent edition read and commit on this connection.
pub(super) fn verify_manifest(db: &super::ReadSession<'_>) -> Result<(), ReadError> {
    use crate::migrations::{VERSION, missing_ledger, verified_prefix};
    match verified_prefix(db.connection, true, db.query_seconds) {
        Ok(count) if (8..=VERSION as usize).contains(&count) => {
            verify_publication(|| {
                let status = query::<1>(
                    db,
                    "SELECT TRIM(CHAR(generation)) FROM chaddr.publication_status WITH RS USE AND KEEP SHARE LOCKS",
                    &[],
                    1,
                )?;
                Ok(!status.is_empty())
            })?;
        }
        // The sealed projection returns no rows on any divergence, including a
        // removed eighth row. A genuine 007 still has the old projection.
        Ok(7) => (),
        Err(crate::DbError::Diagnostic { state, native, .. }) if missing_ledger(&state, native) => {
            // Legacy 006 only when its DBA explicitly granted ledger SELECT.
            if verified_prefix(db.connection, false, db.query_seconds).ok() != Some(6) {
                return Err(ReadError::Schema);
            }
        }
        _ => return Err(ReadError::Schema),
    }
    Ok(())
}

// Db2 can evaluate the maximum event generation before waiting for a concurrent
// activation on the pointer. Recheck only an empty result, once, in the same
// ledger-locked transaction. A persistent inconsistency still fails closed.
fn verify_publication(
    mut present: impl FnMut() -> Result<bool, ReadError>,
) -> Result<(), ReadError> {
    if present()? || present()? {
        Ok(())
    } else {
        Err(ReadError::Schema)
    }
}

#[derive(Serialize)]
pub struct Edition {
    #[serde(flatten)]
    public: EditionInfo,
    #[serde(skip)]
    pub(crate) attempt: String,
}

pub fn edition(
    db: &super::ReadSession<'_>,
    digest: Option<&str>,
    historical_reads: bool,
) -> Result<Edition, ReadError> {
    let mut sql = String::from(
        "SELECT ARCHIVE_SHA256, EFFECTIVE_DATE, EDITION_CODE, TRIM(CHAR(EXPECTED_ROWS)), TRIM(CHAR(ATTEMPT_ID)) FROM CHADDR.EDITIONS WHERE ",
    );
    let mut args = Vec::new();
    if let Some(id) = digest {
        if !historical_reads {
            sql.push_str("IS_CURRENT=1 AND ");
        }
        sql.push_str("ARCHIVE_SHA256=CAST(? AS CHAR(64))");
        args.push(id.to_owned());
    } else {
        sql.push_str("IS_CURRENT=1");
    }
    sql.push_str(" WITH RS USE AND KEEP SHARE LOCKS");
    let row = query(db, &sql, &args, 1)?.pop();
    let [id, effective_date, code, records, attempt] = row.ok_or(if digest.is_some() {
        ReadError::Edition
    } else {
        ReadError::Unavailable
    })?;
    Ok(Edition {
        public: EditionInfo {
            id,
            effective_date,
            code,
            records: records.parse().map_err(|_| ReadError::Result)?,
        },
        attempt,
    })
}

// Db2's single-argument UPPER leaves both forms of sharp S unchanged.
// de_CH expands the Windows-1252 source ß. Fold both spellings in user
// input as well, including the Unicode capital form absent from the ZIP.
pub(super) fn match_text(value: &str) -> String {
    value.replace(['ß', 'ẞ'], "ss")
}

pub(crate) fn prefix(value: &str) -> String {
    let mut pattern = String::new();
    for c in value.chars() {
        if matches!(c, '%' | '_' | '!') {
            pattern.push('!');
        }
        if matches!(c, 'ß' | 'ẞ') {
            pattern.push_str("ss");
        } else {
            pattern.push(c);
        }
    }
    pattern.push('%');
    pattern
}

fn name_match(columns: &[&str], exact: bool, text: &str, args: &mut Vec<String>) -> String {
    let comparison = if exact {
        "=UPPER(CAST(? AS VARCHAR(512)))"
    } else {
        " LIKE UPPER(CAST(? AS VARCHAR(512))) ESCAPE '!'"
    };
    let pattern = if exact {
        match_text(text)
    } else {
        prefix(text)
    };
    let predicates: Vec<_> = columns
        .iter()
        .map(|column| {
            args.push(pattern.clone());
            format!("UPPER({column},'de_CH'){comparison}")
        })
        .collect();
    format!("({})", predicates.join(" OR "))
}

pub fn lookup(
    db: &super::ReadSession<'_>,
    f: &Filters,
    exact: bool,
    edition: Edition,
) -> Result<Matches, ReadError> {
    let mut sql = String::from(
        "SELECT b.HAUSKEY,l.POSTLEITZAHL,l.ORTBEZ27,s.STRBEZL,COALESCE(b.HNR,'')||COALESCE(b.HNRA,''),l.KANTON FROM CHADDR.H01 l JOIN CHADDR.H04 s ON s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP JOIN LATERAL (SELECT b.HAUSKEY,b.K_HAUSKEY,b.HNR,b.HNRA FROM CHADDR.H06 b WHERE b.ATTEMPT_ID=s.ATTEMPT_ID AND b.K_STRID=s.K_STRID",
    );
    let mut args = Vec::new();
    // The global order groups each street before ordering by building ID. Filter
    // the house first, then retain at most the global limit for each street.
    if exact || !f.house.is_empty() {
        sql.push_str(
            " AND UPPER(COALESCE(b.HNR,'')||COALESCE(b.HNRA,''),'de_CH')=UPPER(CAST(? AS VARCHAR(96)))",
        );
        args.push(match_text(&f.house));
    }
    sql.push_str(" ORDER BY b.K_HAUSKEY FETCH FIRST 21 ROWS ONLY) b ON 1=1 WHERE l.ATTEMPT_ID=CAST(? AS BIGINT)");
    args.push(edition.attempt.clone());
    if !f.postcode.is_empty() {
        sql.push_str(" AND l.POSTLEITZAHL=CAST(? AS VARCHAR(4))");
        args.push(f.postcode.clone());
    }
    if !f.locality.is_empty() {
        let canonical = name_match(&["l.ORTBEZ18", "l.ORTBEZ27"], true, &f.locality, &mut args);
        let alias = name_match(&["a.ORTBEZ18", "a.ORTBEZ27"], true, &f.locality, &mut args);
        sql.push_str(&format!(" AND ({canonical} OR EXISTS (SELECT 1 FROM CHADDR.H02 a WHERE a.ATTEMPT_ID=l.ATTEMPT_ID AND a.K_ONRP=l.K_ONRP AND a.BEZTYP='2' AND {alias}))"));
    }
    if !f.street.is_empty() {
        let canonical = name_match(
            &["s.STRBEZL", "s.STRBEZK", "s.STRBEZ2L", "s.STRBEZ2K"],
            exact,
            &f.street,
            &mut args,
        );
        let alias = name_match(
            &["a.STRBEZAL", "a.STRBEZAK", "a.STRBEZA2L", "a.STRBEZA2K"],
            exact,
            &f.street,
            &mut args,
        );
        // Guide pp. 13–14 permits standalone French alternative names in Biel.
        let eligible = if exact {
            " AND l.K_BFSNR=371 AND INTEGER(a.STRBEZ_SPC)=2 AND INTEGER(a.STRTYP) IN (2,3)"
        } else {
            ""
        };
        sql.push_str(&format!(" AND ({canonical} OR EXISTS (SELECT 1 FROM CHADDR.H05 a WHERE a.ATTEMPT_ID=s.ATTEMPT_ID AND a.K_STRID=s.K_STRID{eligible} AND {alias}))"));
    }
    sql.push_str(" ORDER BY l.POSTLEITZAHL,l.K_ONRP,s.STRBEZL,s.K_STRID,b.K_HAUSKEY FETCH FIRST 21 ROWS ONLY");
    Ok(matches(edition, query(db, &sql, &args, 21)?))
}

pub(crate) fn matches(edition: Edition, mut rows: Vec<[String; 6]>) -> Matches {
    let truncated = rows.len() > 20;
    let outcome = Outcome::from_candidate_count(rows.len());
    rows.truncate(20);
    let addresses = rows
        .into_iter()
        .map(|[id, postcode, locality, street, house, canton]| Address {
            id,
            postcode,
            locality,
            street,
            house,
            canton,
        })
        .collect();
    Matches {
        edition: edition.public,
        outcome,
        truncated,
        addresses,
    }
}

#[derive(Serialize)]
pub struct Suggestion {
    pub postcode: String,
    pub locality: String,
    pub street: String,
}
#[derive(Serialize)]
pub struct Suggestions {
    edition: Edition,
    suggestions: Vec<Suggestion>,
}

pub fn suggest(
    db: &super::ReadSession<'_>,
    f: &Filters,
    edition: Edition,
) -> Result<Suggestions, ReadError> {
    let mut args = vec![edition.attempt.clone()];
    let mut sql;
    if f.kind == "street" {
        sql = String::from(
            "SELECT DISTINCT l.POSTLEITZAHL,l.ORTBEZ27,s.STRBEZL FROM CHADDR.H01 l JOIN CHADDR.H04 s ON s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP WHERE l.ATTEMPT_ID=CAST(? AS BIGINT) AND l.POSTLEITZAHL=CAST(? AS VARCHAR(4))",
        );
        args.push(f.postcode.clone());
        if !f.locality.is_empty() {
            sql.push_str(" AND UPPER(l.ORTBEZ27,'de_CH')=UPPER(CAST(? AS VARCHAR(512)))");
            args.push(match_text(&f.locality));
        }
        sql.push_str(" AND ");
        sql.push_str(&name_match(&["s.STRBEZL"], false, &f.prefix, &mut args));
    } else {
        sql = String::from(
            "SELECT DISTINCT l.POSTLEITZAHL,l.ORTBEZ27,CAST('' AS VARCHAR(1)) FROM CHADDR.H01 l WHERE l.ATTEMPT_ID=CAST(? AS BIGINT) AND ",
        );
        sql.push_str(&name_match(
            &["l.POSTLEITZAHL", "l.ORTBEZ27"],
            false,
            &f.prefix,
            &mut args,
        ));
    }
    sql.push_str(" ORDER BY 1,2,3 FETCH FIRST 12 ROWS ONLY");
    let suggestions = query(db, &sql, &args, 12)?
        .into_iter()
        .map(|[postcode, locality, street]| Suggestion {
            postcode,
            locality,
            street,
        })
        .collect();
    Ok(Suggestions {
        edition,
        suggestions,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sharp_s_matches_in_prefix_and_exact_parameters() {
        assert_eq!(prefix("Straße!_"), "Strasse!!!_%");
        let mut args = Vec::new();
        name_match(&["s.STRBEZL"], true, "STRAẞE", &mut args);
        assert_eq!(args, ["STRAssE"]);
    }

    #[test]
    fn prefix_preserves_literals_and_binds_user_text() {
        assert_eq!(prefix("A_%!"), "A!_!%!!%");
        let mut args = Vec::new();
        let sql = name_match(&["s.STRBEZL"], false, "d'École", &mut args);
        assert_eq!(args, ["d'École%"]);
        assert!(!sql.contains("École"));
    }
}

#[cfg(test)]
mod publication_tests {
    use super::{ReadError, verify_publication};

    #[test]
    fn only_recheck_an_empty_publication_status_once() {
        for (statuses, expected) in [
            (&[true][..], true),
            (&[false, true], true),
            (&[false, false], false),
        ] {
            let mut answers = statuses.iter();
            let result = verify_publication(|| answers.next().copied().ok_or(ReadError::Result));
            if expected {
                assert!(result.is_ok());
            } else {
                assert!(matches!(result, Err(ReadError::Schema)));
            }
            assert_eq!(answers.len(), 0);
        }

        let mut calls = 0;
        let result = verify_publication(|| {
            calls += 1;
            Err(ReadError::TextLength)
        });
        assert!(matches!(result, Err(ReadError::TextLength)));
        assert_eq!(calls, 1);
    }
}
