use odbc_api::{Connection, Cursor, IntoParameter, parameter::VarCharArray};
use serde::Serialize;

use crate::{ApiError, Filters};

/// These queries select fixed-width source columns. A truncation is a server fault.
pub(crate) fn query<const N: usize>(
    db: &Connection<'_>,
    statement: &str,
    parameters: &[String],
    limit: usize,
) -> Result<Vec<[String; N]>, ApiError> {
    let parameters: Vec<_> = parameters
        .iter()
        .map(|p| p.as_str().into_parameter())
        .collect();
    let mut cursor = db
        .execute(statement, parameters.as_slice(), Some(12))?
        .ok_or(ApiError::Result)?;
    let mut rows = Vec::new();
    while let Some(mut row) = cursor.next_row()? {
        if rows.len() == limit {
            return Err(ApiError::Result);
        }
        let mut values = std::array::from_fn(|_| String::new());
        for (index, value) in values.iter_mut().enumerate() {
            let mut column = VarCharArray::<1024>::default();
            row.get_data(index as u16 + 1, &mut column)?;
            if !column.is_complete() {
                return Err(ApiError::Result);
            }
            *value = std::str::from_utf8(column.as_bytes().ok_or(ApiError::Result)?)
                .map_err(|_| ApiError::Result)?
                .to_owned();
        }
        rows.push(values);
    }
    Ok(rows)
}

pub fn verify_server(db: &Connection<'_>, expected: &str, reader: &str) -> Result<(), ApiError> {
    let row = query::<2>(db, "VALUES(CURRENT SERVER,SESSION_USER)", &[], 1)?
        .pop()
        .ok_or(ApiError::Result)?;
    if row[0].trim_end() != expected || row[1].trim_end() != reader {
        return Err(ApiError::Result);
    }
    Ok(())
}

#[derive(Serialize)]
pub struct Edition {
    pub id: String,
    pub effective_date: String,
    pub code: String,
    pub records: u64,
    #[serde(skip)]
    pub(crate) attempt: String,
}

pub fn edition(
    db: &Connection<'_>,
    digest: Option<&str>,
    historical_reads: bool,
) -> Result<Edition, ApiError> {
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
        ApiError::Edition
    } else {
        ApiError::Unavailable
    })?;
    Ok(Edition {
        id,
        effective_date,
        code,
        records: records.parse().map_err(|_| ApiError::Result)?,
        attempt,
    })
}

pub(crate) fn prefix(value: &str) -> String {
    let mut pattern = String::new();
    for c in value.chars() {
        if matches!(c, '%' | '_' | '!') {
            pattern.push('!');
        }
        pattern.push(c);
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
    let pattern = if exact { text.to_owned() } else { prefix(text) };
    let predicates: Vec<_> = columns
        .iter()
        .map(|column| {
            args.push(pattern.clone());
            format!("UPPER({column}){comparison}")
        })
        .collect();
    format!("({})", predicates.join(" OR "))
}

#[derive(Serialize)]
pub struct Address {
    id: String,
    postcode: String,
    locality: String,
    street: String,
    house: String,
    canton: String,
}

#[derive(Serialize)]
pub struct Matches {
    edition: Edition,
    pub outcome: &'static str,
    truncated: bool,
    addresses: Vec<Address>,
}

pub fn lookup(
    db: &Connection<'_>,
    f: &Filters,
    exact: bool,
    edition: Edition,
) -> Result<Matches, ApiError> {
    let mut sql = String::from(
        "SELECT b.HAUSKEY,l.POSTLEITZAHL,l.ORTBEZ27,s.STRBEZL,COALESCE(b.HNR,'')||COALESCE(b.HNRA,''),l.KANTON FROM CHADDR.H01 l JOIN CHADDR.H04 s ON s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP JOIN LATERAL (SELECT b.HAUSKEY,b.K_HAUSKEY,b.HNR,b.HNRA FROM CHADDR.H06 b WHERE b.ATTEMPT_ID=s.ATTEMPT_ID AND b.K_STRID=s.K_STRID",
    );
    let mut args = Vec::new();
    // The global order groups each street before ordering by building ID. Filter
    // the house first, then retain at most the global limit for each street.
    if exact || !f.house.is_empty() {
        sql.push_str(
            " AND UPPER(COALESCE(b.HNR,'')||COALESCE(b.HNRA,''))=UPPER(CAST(? AS VARCHAR(96)))",
        );
        args.push(f.house.clone());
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
    let outcome = match rows.len() {
        0 => "none",
        1 => "unique",
        _ => "multiple",
    };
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
        edition,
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
    db: &Connection<'_>,
    f: &Filters,
    edition: Edition,
) -> Result<Suggestions, ApiError> {
    let mut args = vec![edition.attempt.clone()];
    let mut sql;
    if f.kind == "street" {
        sql = String::from(
            "SELECT DISTINCT l.POSTLEITZAHL,l.ORTBEZ27,s.STRBEZL FROM CHADDR.H01 l JOIN CHADDR.H04 s ON s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP WHERE l.ATTEMPT_ID=CAST(? AS BIGINT) AND l.POSTLEITZAHL=CAST(? AS VARCHAR(4))",
        );
        args.push(f.postcode.clone());
        if !f.locality.is_empty() {
            sql.push_str(" AND UPPER(l.ORTBEZ27)=UPPER(CAST(? AS VARCHAR(512)))");
            args.push(f.locality.clone());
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
    fn prefix_preserves_literals_and_binds_user_text() {
        assert_eq!(prefix("A_%!"), "A!_!%!!%");
        let mut args = Vec::new();
        let sql = name_match(&["s.STRBEZL"], false, "d'École", &mut args);
        assert_eq!(args, ["d'École%"]);
        assert!(!sql.contains("École"));
    }
}
