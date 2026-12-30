//! Read one already resolved edition in the caller's snapshot transaction.
//! Numbered parameters are first used in order so both native drivers bind
//! the same slots. All interpolated SQL fragments are application constants.
use crate::{Error, Session};
use serde_json::{Value, json};
use swiss_address_protocol::{
    Filters, Operation,
    response::{Address, Edition, Matches, Outcome},
};

const OPTIONS: usize = 12;
const ADDRESSES: usize = 20;

pub(crate) fn lookup(
    tx: &mut Session<'_>,
    f: &Filters,
    op: Operation,
    edition: Edition,
    attempt: i64,
) -> Result<Value, Error> {
    let attempt = attempt.to_string();
    match op {
        Operation::Localities => localities(tx, f, edition, attempt),
        Operation::Streets => streets(tx, f, edition, attempt),
        Operation::Houses => houses(tx, f, edition, attempt),
        Operation::Suggest => suggest(tx, f, edition, attempt),
        Operation::Search | Operation::Validate | Operation::Selection => {
            let (sql, args) = if f.locality_id.is_some() || op == Operation::Selection {
                selection(f, attempt)?
            } else {
                text_query(f, op == Operation::Validate, attempt)
            };
            let rows = tx.rows(&sql, &args, ADDRESSES + 1)?;
            Ok(json!(matches(edition, rows)))
        }
        Operation::Ready | Operation::Edition => Err(Error::Invalid),
    }
}

// In PostgreSQL C.UTF-8, UPPER('ß') stays 'ß'. Rust expands it to
// 'SS'. Expand explicitly in SQL for this Windows-1252 source character,
// and handle Unicode capital sharp S in user input before comparison.
fn folded(value: &str) -> String {
    value.replace('ẞ', "ß").to_uppercase()
}

fn prefix(value: &str) -> String {
    let mut pattern = String::with_capacity(value.len() + 1);
    for c in folded(value).chars() {
        if matches!(c, '%' | '_' | '!') {
            pattern.push('!');
        }
        pattern.push(c);
    }
    pattern.push('%');
    pattern
}

fn locality_id(f: &Filters) -> Result<String, Error> {
    Ok(f.locality_id
        .as_ref()
        .ok_or(Error::Invalid)?
        .as_str()
        .to_owned())
}

fn selection(f: &Filters, attempt: String) -> Result<(String, Vec<String>), Error> {
    let mut sql = include_str!("queries/selection.sql").to_owned();
    let mut args = vec![attempt, locality_id(f)?];
    if let Some(id) = &f.street_id {
        sql.push_str(" AND s.k_strid = CAST($3 AS BIGINT)");
        args.push(id.as_str().to_owned());
    }
    if let Some(id) = &f.house_id {
        sql.push_str(" AND b.k_hauskey = CAST($4 AS BIGINT)");
        args.push(id.as_str().to_owned());
    }
    sql.push_str(" ORDER BY s.strbezl, s.k_strid, CAST(b.hnr AS INTEGER) NULLS LAST, UPPER(REPLACE(COALESCE(b.hnra, ''), 'ß', 'ss')), b.k_hauskey LIMIT 21");
    Ok((sql, args))
}

// Db2 blank-pads character comparisons for equality. Trim trailing ASCII
// spaces only for those comparisons, preserving the actual source spelling.
fn names(columns: &[&str], exact: bool, slot: usize) -> String {
    columns
        .iter()
        .map(|column| {
            if exact {
                format!("UPPER(REPLACE(RTRIM({column}), 'ß', 'ss')) = ${slot}")
            } else {
                format!("UPPER(REPLACE({column}, 'ß', 'ss')) LIKE ${slot} ESCAPE '!'")
            }
        })
        .collect::<Vec<_>>()
        .join(" OR ")
}

fn text_query(f: &Filters, exact: bool, attempt: String) -> (String, Vec<String>) {
    let mut sql = include_str!("queries/lookup.sql").to_owned();
    let mut args = vec![attempt];
    if !f.postcode.is_empty() {
        sql.push_str(" AND l.postleitzahl = $2");
        args.push(f.postcode.clone());
    }
    if !f.locality.is_empty() {
        args.push(folded(&f.locality));
        let official = names(&["l.ortbez18", "l.ortbez27"], true, args.len());
        let alias = names(&["a.ortbez18", "a.ortbez27"], true, args.len());
        sql.push_str(&format!(
            " AND ({official} OR EXISTS (
                SELECT 1 FROM r02 a WHERE a.attempt_id = l.attempt_id AND a.k_onrp = l.k_onrp
                    AND a.beztyp = '2' AND ({alias})))"
        ));
    }
    if !f.street.is_empty() {
        args.push(if exact {
            folded(&f.street)
        } else {
            prefix(&f.street)
        });
        let official = names(
            &["s.strbezl", "s.strbezk", "s.strbez2l", "s.strbez2k"],
            exact,
            args.len(),
        );
        let alias = names(
            &["a.strbezal", "a.strbezak", "a.strbeza2l", "a.strbeza2k"],
            exact,
            args.len(),
        );
        // Standalone alternative labels are valid only for French street
        // aliases in Biel. Other aliases can assist a prefix search.
        let eligible = if exact {
            " AND l.k_bfsnr = 371 AND CAST(a.strbez_spc AS INTEGER) = 2 AND CAST(a.strtyp AS INTEGER) IN (2, 3)"
        } else {
            ""
        };
        sql.push_str(&format!(
            " AND ({official} OR EXISTS (
                SELECT 1 FROM r05 a WHERE a.attempt_id = s.attempt_id AND a.k_strid = s.k_strid
                    {eligible} AND ({alias})))"
        ));
    }
    if exact || !f.house.is_empty() {
        args.push(folded(&f.house));
        sql.push_str(&format!(
            " AND UPPER(REPLACE(RTRIM(COALESCE(b.hnr, '') || COALESCE(b.hnra, '')), 'ß', 'ss')) = ${}",
            args.len()
        ));
    }
    sql.push_str(" ORDER BY l.postleitzahl, l.k_onrp, s.strbezl, s.k_strid, b.k_hauskey LIMIT 21");
    (sql, args)
}

fn matches(edition: Edition, mut rows: Vec<[String; 6]>) -> Matches {
    let truncated = rows.len() > ADDRESSES;
    let outcome = Outcome::from_candidate_count(rows.len());
    rows.truncate(ADDRESSES);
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

fn suggest(
    tx: &mut Session<'_>,
    f: &Filters,
    edition: Edition,
    attempt: String,
) -> Result<Value, Error> {
    let mut args = vec![attempt, prefix(&f.prefix)];
    let mut sql = if f.kind == "street" {
        args.push(f.postcode.clone());
        let mut sql = String::from(
            "SELECT DISTINCT l.postleitzahl, l.ortbez27, s.strbezl
             FROM r01 l JOIN r04 s ON s.attempt_id = l.attempt_id AND s.k_onrp = l.k_onrp
             WHERE l.attempt_id = CAST($1 AS BIGINT)
               AND UPPER(REPLACE(s.strbezl, 'ß', 'ss')) LIKE $2 ESCAPE '!' AND l.postleitzahl = $3",
        );
        if !f.locality.is_empty() {
            sql.push_str(" AND UPPER(REPLACE(RTRIM(l.ortbez27), 'ß', 'ss')) = $4");
            args.push(folded(&f.locality));
        }
        sql
    } else {
        String::from(
            "SELECT DISTINCT postleitzahl, ortbez27, CAST('' AS TEXT)
             FROM r01 WHERE attempt_id = CAST($1 AS BIGINT)
               AND (postleitzahl LIKE $2 ESCAPE '!' OR UPPER(REPLACE(ortbez27, 'ß', 'ss')) LIKE $2 ESCAPE '!')",
        )
    };
    sql.push_str(" ORDER BY 1, 2, 3 LIMIT 12");
    let suggestions: Vec<_> = tx.rows(&sql, &args, OPTIONS)?.into_iter()
        .map(|[postcode, locality, street]| json!({ "postcode": postcode, "locality": locality, "street": street }))
        .collect();
    Ok(json!({"edition": edition, "suggestions": suggestions}))
}

fn options<const N: usize>(rows: &mut Vec<[String; N]>) -> bool {
    let truncated = rows.len() > OPTIONS;
    rows.truncate(OPTIONS);
    truncated
}

fn localities(
    tx: &mut Session<'_>,
    f: &Filters,
    edition: Edition,
    attempt: String,
) -> Result<Value, Error> {
    let text = &f.prefix;
    let postal = text.bytes().all(|c| c.is_ascii_digit());
    let mut rows = if postal {
        tx.rows(
            include_str!("queries/locality_code.sql"),
            &[attempt.clone(), prefix(text)],
            OPTIONS + 1,
        )?
    } else {
        tx.rows(
            include_str!("queries/locality_name.sql"),
            &[attempt.clone(), folded(text), prefix(text)],
            OPTIONS + 1,
        )?
    };
    let length = text.chars().count();
    if rows.is_empty()
        && (4..=28).contains(&length)
        && text
            .chars()
            .all(|c| c.is_alphabetic() || matches!(c, ' ' | '-' | '’' | '\''))
    {
        let start: String = text.chars().take(2).collect();
        rows = tx.rows(
            include_str!("queries/locality_near.sql"),
            &[attempt, prefix(&start), length.to_string()],
            128,
        )?;
        rows.retain(|row| one_edit(text, &row[2]));
    }
    let truncated = options(&mut rows);
    let auto_select = postal && text.len() == 4 && rows.len() == 1 && rows[0][1] == *text;
    let suggestions: Vec<_> = rows.into_iter().map(|[id, postcode, locality, canton, supplement, matched_name]| {
        json!({ "id": id, "postcode": postcode, "locality": locality, "canton": canton, "supplement": supplement, "matched_name": matched_name })
    }).collect();
    Ok(
        json!({ "edition": edition, "suggestions": suggestions, "auto_select": auto_select, "truncated": truncated }),
    )
}

/// The fallback examines only 128 candidates with a common two-character
/// prefix and at most one code point of length difference.
fn one_edit(a: &str, b: &str) -> bool {
    let a: Vec<_> = a.to_lowercase().chars().collect();
    let b: Vec<_> = b.to_lowercase().chars().collect();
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
    short[mismatch..] == long[mismatch + 1..]
}

fn streets(
    tx: &mut Session<'_>,
    f: &Filters,
    edition: Edition,
    attempt: String,
) -> Result<Value, Error> {
    let mut args = vec![attempt, locality_id(f)?];
    let statement = if f.prefix.is_empty() {
        include_str!("queries/street_browse.sql")
    } else {
        args.push(folded(&f.prefix));
        args.push(prefix(&f.prefix));
        include_str!("queries/street_name.sql")
    };
    let mut rows = tx.rows(statement, &args, OPTIONS + 1)?;
    let truncated = options(&mut rows);
    let suggestions: Vec<_> = rows.into_iter().map(|[id, street, matched_name]| {
        json!({"id": id, "street": street, "matched_name": matched_name})
    }).collect();
    Ok(json!({"edition": edition, "suggestions": suggestions, "truncated": truncated}))
}

fn houses(
    tx: &mut Session<'_>,
    f: &Filters,
    edition: Edition,
    attempt: String,
) -> Result<Value, Error> {
    let args = [
        attempt,
        locality_id(f)?,
        f.street_id
            .as_ref()
            .ok_or(Error::Invalid)?
            .as_str()
            .to_owned(),
        prefix(&f.prefix),
        u8::from(f.unnumbered).to_string(),
    ];
    let mut rows = tx.rows(include_str!("queries/houses.sql"), &args, OPTIONS + 1)?;
    let truncated = options(&mut rows);
    let suggestions: Vec<_> = rows
        .into_iter()
        .map(|[id, house]| json!({"id": id, "house": house}))
        .collect();
    Ok(json!({"edition": edition, "suggestions": suggestions, "truncated": truncated}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lookup_binds_literal_prefixes_and_blank_exact_house() {
        let f = Filters {
            locality: "L'École".to_owned(),
            street: "A_%!".to_owned(),
            ..Filters::default()
        };
        let (sql, args) = text_query(&f, false, "1".into());
        assert_eq!(args, ["1", "L'ÉCOLE", "A!_!%!!%"]);
        assert!(!sql.contains("École"));
        assert!(!sql.contains("A_%!"));
        let (_, args) = text_query(&f, true, "1".into());
        assert_eq!(args, ["1", "L'ÉCOLE", "A_%!", ""]);
    }

    #[test]
    fn sharp_s_expands_before_matching() {
        assert_eq!(folded("Straße"), "STRASSE");
        assert_eq!(prefix("straẞe"), "STRASSE%");
    }

    #[test]
    fn spelling_fallback_counts_edits_by_unicode_scalar() {
        for (a, b) in [
            ("Wintertur", "Winterthur"),
            ("Écôle", "école"),
            ("Café", "Caf"),
        ] {
            assert!(one_edit(a, b));
            assert!(one_edit(b, a));
        }
        assert!(!one_edit("Winterdorf", "Winterthur"));
        assert!(!one_edit("ABCDE", "ABEDC"));
    }
}
