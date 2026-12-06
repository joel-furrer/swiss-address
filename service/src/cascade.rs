//! Edition-scoped selection by ONRP, STRID and HAUSKEY.
use crate::db::{self, Matches, prefix, query};
use crate::{ApiError, Filters};
use odbc_api::Connection;
use serde::Deserialize;
use serde_json::{Value, json};

macro_rules! source_id {
    ($name:ident, $width:literal) => {
        #[derive(Deserialize)]
        #[serde(try_from = "String")]
        pub(crate) struct $name(String);

        impl TryFrom<String> for $name {
            type Error = &'static str;
            fn try_from(value: String) -> Result<Self, Self::Error> {
                if value.is_empty()
                    || value.len() > $width
                    || !value.bytes().all(|c| c.is_ascii_digit())
                {
                    return Err("Invalid directory identifier.");
                }
                Ok(Self(value))
            }
        }
    };
}

source_id!(LocalityId, 10);
source_id!(StreetId, 13);
source_id!(HouseId, 13);

const LIST_LIMIT: usize = 12;

fn options<const N: usize>(rows: &mut Vec<[String; N]>) -> bool {
    let truncated = rows.len() > LIST_LIMIT;
    rows.truncate(LIST_LIMIT);
    truncated
}

/// Compare complete Unicode names after case folding to lowercase. The candidate
/// query limits this optional fallback to 128 short names beginning with the same two letters.
fn one_edit(a: &str, b: &str) -> bool {
    let a: Vec<char> = a.to_lowercase().chars().collect();
    let b: Vec<char> = b.to_lowercase().chars().collect();
    let (short, long) = if a.len() <= b.len() {
        (&a, &b)
    } else {
        (&b, &a)
    };
    if short.len() == long.len() {
        return short.iter().zip(long).filter(|(a, b)| a != b).count() <= 1;
    }
    if long.len() != short.len() + 1 {
        return false;
    }
    let mismatch = short
        .iter()
        .zip(long)
        .position(|(a, b)| a != b)
        .unwrap_or(short.len());
    short[mismatch..] == long[(mismatch + 1)..]
}

pub fn localities(db: &Connection<'_>, f: &Filters) -> Result<Value, ApiError> {
    let edition = db::edition(db, f.version.as_deref())?;
    let attempt = &edition.attempt;
    let text = &f.prefix;
    let postal = text.bytes().all(|c| c.is_ascii_digit());
    let mut rows = if postal {
        query(
            db,
            include_str!("cascade/locality_code.sql"),
            &[attempt.clone(), prefix(text)],
            LIST_LIMIT + 1,
        )?
    } else {
        query(
            db,
            include_str!("cascade/locality_name.sql"),
            &[text.clone(), attempt.clone(), prefix(text), attempt.clone()],
            LIST_LIMIT + 1,
        )?
    };
    if rows.is_empty()
        && (4..=28).contains(&text.chars().count())
        && text
            .chars()
            .all(|c| c.is_alphabetic() || matches!(c, ' ' | '-' | '’' | '\''))
    {
        let start: String = text.chars().take(2).collect();
        rows = query(
            db,
            include_str!("cascade/locality_near.sql"),
            &[
                attempt.clone(),
                prefix(&start),
                text.chars().count().to_string(),
            ],
            128,
        )?;
        rows.retain(|row| one_edit(text, &row[2]));
    }
    let truncated = options(&mut rows);
    let auto_select = postal && text.len() == 4 && rows.len() == 1 && rows[0][1] == *text;
    let suggestions: Vec<_> = rows.into_iter().map(|[id,postcode,locality,canton,supplement,matched_name]| {
        json!({ "id":id,"postcode":postcode,"locality":locality,"canton":canton,"supplement":supplement,"matched_name":matched_name })
    }).collect();
    Ok(
        json!({ "edition":edition,"suggestions":suggestions,"auto_select":auto_select,"truncated":truncated }),
    )
}

pub fn streets(db: &Connection<'_>, f: &Filters) -> Result<Value, ApiError> {
    let edition = db::edition(db, f.version.as_deref())?;
    let mut args = vec![
        edition.attempt.clone(),
        f.locality_id.as_ref().ok_or(ApiError::Result)?.0.clone(),
    ];
    let statement = if f.prefix.is_empty() {
        include_str!("cascade/street_browse.sql")
    } else {
        args.push(f.prefix.clone());
        args.push(prefix(&f.prefix));
        include_str!("cascade/street_name.sql")
    };
    let mut rows = query(db, statement, &args, LIST_LIMIT + 1)?;
    let truncated = options(&mut rows);
    let suggestions: Vec<_> = rows.into_iter().map(|[id,street,matched_name]| json!({"id":id,"street":street,"matched_name":matched_name})).collect();
    Ok(json!({"edition":edition,"suggestions":suggestions,"truncated":truncated}))
}

pub fn houses(db: &Connection<'_>, f: &Filters) -> Result<Value, ApiError> {
    let edition = db::edition(db, f.version.as_deref())?;
    let args = [
        edition.attempt.clone(),
        f.locality_id.as_ref().ok_or(ApiError::Result)?.0.clone(),
        f.street_id.as_ref().ok_or(ApiError::Result)?.0.clone(),
        prefix(&f.prefix),
        u8::from(f.unnumbered).to_string(),
    ];
    let mut rows = query(
        db,
        include_str!("cascade/houses.sql"),
        &args,
        LIST_LIMIT + 1,
    )?;
    let truncated = options(&mut rows);
    let suggestions: Vec<_> = rows
        .into_iter()
        .map(|[id, house]| json!({"id":id,"house":house}))
        .collect();
    Ok(json!({"edition":edition,"suggestions":suggestions,"truncated":truncated}))
}

pub fn addresses(db: &Connection<'_>, f: &Filters) -> Result<Matches, ApiError> {
    let edition = db::edition(db, f.version.as_deref())?;
    let mut args = vec![
        edition.attempt.clone(),
        f.locality_id.as_ref().ok_or(ApiError::Result)?.0.clone(),
    ];
    let mut statement = include_str!("cascade/addresses.sql").to_owned();
    if let Some(id) = &f.street_id {
        statement.push_str(" AND s.K_STRID=CAST(? AS BIGINT)");
        args.push(id.0.clone());
    }
    if let Some(id) = &f.house_id {
        statement.push_str(" AND b.K_HAUSKEY=CAST(? AS BIGINT)");
        args.push(id.0.clone());
    }
    statement.push_str(" ORDER BY s.STRBEZL,s.K_STRID,INTEGER(b.HNR) NULLS LAST,UPPER(COALESCE(b.HNRA,'')),b.K_HAUSKEY FETCH FIRST 21 ROWS ONLY");
    Ok(db::matches(edition, query(db, &statement, &args, 21)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typo_suggestions_compare_real_names_with_one_edit() {
        for (a, b) in [
            ("Wintertur", "Winterthur"),
            ("Écôle", "école"),
            ("Chur", "Churs"),
            ("Café", "Caf"),
        ] {
            assert!(one_edit(a, b));
            assert!(one_edit(b, a));
        }
        assert!(!one_edit("Winterdorf", "Winterthur"));
        assert!(!one_edit("ABCDE", "ABEDC"));
    }

    #[test]
    fn ids_reject_non_decimal_and_oversized_source_keys() {
        assert!(LocalityId::try_from("000001".to_owned()).is_ok());
        for value in ["", "２", "+1", "18446744073709551615"] {
            assert!(HouseId::try_from(value.to_owned()).is_err());
        }
        assert!(LocalityId::try_from("12345678901".to_owned()).is_err());
        assert!(StreetId::try_from("1234567890123".to_owned()).is_ok());
    }
}
