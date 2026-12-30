//! Storage of the nine source families and their edition-level checks.
//! The independent field comparison verifies header, positions and counts.
//! Deferred references permit arbitrary source order but must hold at commit.

use crate::{Error, Session};

pub(crate) const SOURCE_SCHEMA: &str = include_str!("schema/001_source.sql");

/// Lexical columns in original wire order after the record discriminator.
pub(crate) const COLUMNS: [&str; 9] = [
    "vdat,zcode",
    "onrp,bfsnr,plz_typ,postleitzahl,plz_zz,gplz,ortbez18,ortbez27,kanton,sprachcode,sprachcode_abw,briefz_durch,gilt_ab_dat,plz_briefzust,plz_coff",
    "onrp,laufnummer,beztyp,sprachcode,ortbez18,ortbez27",
    "bfsnr,gemeindename,kanton,agglonr",
    "strid,onrp,strbezk,strbezl,strbez2k,strbez2l,str_lok_typ,strbez_spc,strbez_coff,str_ganzfach,str_fach_onrp",
    "strid_alt,strid,strtyp,strbezak,strbezal,strbeza2k,strbeza2l,str_lok_typ,strbez_spc",
    "hauskey,strid,hnr,hnra,hnr_coff,ganzfach,fach_onrp",
    "hauskey_alt,hauskey,geb_bez_alt,gebtyp",
    "hauskey,aplz,bbz_plz,botenbez,etappen_nr,lauf_nr,ndepot",
];

struct Audit {
    differences: i64,
    counts: [(&'static str, String); 9],
}

fn audit(tx: &mut Session<'_>, attempt: &str) -> Result<Audit, Error> {
    let args = [attempt.to_owned()];
    let [reference] = tx
        .rows(include_str!("schema/references.sql"), &args, 1)?
        .pop()
        .ok_or(Error::Invalid)?;
    match reference.as_str() {
        "valid" => (),
        "missing" => return Err(Error::Integrity("missing mandatory record family")),
        "base" => return Err(Error::Integrity("unknown base postcode")),
        "delivery" => return Err(Error::Integrity("inconsistent delivery office")),
        "street" => return Err(Error::Integrity("unknown street PO box office")),
        "building" => return Err(Error::Integrity("unknown building PO box office")),
        _ => return Err(Error::Invalid),
    }
    let [
        district,
        route,
        different,
        paired_zero,
        missing,
        suffix,
        unrouted,
        no_centre,
        unresolved,
        aliases,
        territories,
    ] = tx
        .rows(include_str!("schema/observations.sql"), &args, 1)?
        .pop()
        .ok_or(Error::Invalid)?;
    if district != "0" {
        return Err(Error::Integrity("unknown delivery district postcode"));
    }
    if route != "0" {
        return Err(Error::Integrity("unknown routing postcode"));
    }
    Ok(Audit {
        differences: different.parse().map_err(|_| Error::Invalid)?,
        counts: [
            ("ROUTE_APLZ_DIFFERENT", different),
            ("ROUTE_CODES_ZERO", paired_zero),
            ("HOUSE_DESIGNATION_MISSING", missing),
            ("HOUSE_SUFFIX_ONLY", suffix),
            ("BUILDING_WITHOUT_ROUTE", unrouted),
            ("ZERO_AGGLOMERATION", no_centre),
            ("UNRESOLVED_AGGLOMERATION", unresolved),
            ("UNKNOWN_LOCALITY_ALIAS", aliases),
            ("UNKNOWN_TERRITORIAL_CODE", territories),
        ],
    })
}

pub(crate) fn validate_import(tx: &mut Session<'_>, attempt: i64) -> Result<i64, Error> {
    // Without statistics SQLite can start a postcode lookup by visiting
    // every building in an edition. Restrict analysis to the source tables.
    #[cfg(feature = "sqlite")]
    if matches!(tx, Session::Sqlite(_)) {
        tx.batch(
            "ANALYZE r00; ANALYZE r01; ANALYZE r02; ANALYZE r03; ANALYZE r04;
                  ANALYZE r05; ANALYZE r06; ANALYZE r07; ANALYZE r08;",
        )?;
    }
    // PostgreSQL can estimate one row for a newly loaded attempt absent from
    // the preceding edition's statistics, then repeatedly scan all its routes.
    // Resolve deferred references and refresh only the application tables.
    // The PostgreSQL importer needs table ownership or MAINTAIN on these tables.
    #[cfg(feature = "postgres")]
    if matches!(tx, Session::Postgres(_)) {
        tx.batch(
            "SET CONSTRAINTS ALL IMMEDIATE;
             ANALYZE r00,r01,r02,r03,r04,r05,r06,r07,r08;",
        )?;
    }
    let attempt = attempt.to_string();
    let audit = audit(tx, &attempt)?;
    for (rule, count) in audit.counts {
        if tx.execute(
            "INSERT INTO source_audit(attempt_id,rule,occurrences) VALUES (CAST($1 AS BIGINT),$2,CAST($3 AS BIGINT))",
            &[attempt.clone(), rule.to_owned(), count],
        )? != 1 {
            return Err(Error::Integrity("could not record edition audit"));
        }
    }
    Ok(audit.differences)
}

pub(crate) fn validate(tx: &mut Session<'_>, attempt: i64) -> Result<i64, Error> {
    let attempt = attempt.to_string();
    let audit = audit(tx, &attempt)?;
    let stored = tx.rows::<2>(
        "SELECT rule,CAST(occurrences AS TEXT) FROM source_audit WHERE attempt_id=CAST($1 AS BIGINT)",
        &[attempt],
        audit.counts.len(),
    )?;
    if stored.len() != audit.counts.len()
        || audit.counts.iter().any(|(name, count)| {
            !stored
                .iter()
                .any(|[rule, value]| rule == name && value == count)
        })
    {
        return Err(Error::Integrity("edition audit does not match source rows"));
    }
    Ok(audit.differences)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lexical_mapping_includes_every_source_field_in_dictionary_order() {
        let dictionary = include_str!("../../../research/discovery/dictionary.tsv");
        for (tag, &columns) in COLUMNS.iter().enumerate() {
            let names = dictionary
                .lines()
                .skip(1)
                .filter_map(|line| {
                    let mut fields = line.split('\t');
                    let kind = fields.next()?.parse::<usize>().ok()?;
                    let name = fields.next()?;
                    (kind == tag && name != "REC_ART")
                        .then(|| name.to_ascii_lowercase().replace('-', "_"))
                })
                .collect::<Vec<_>>();
            assert_eq!(names.join(","), columns);
        }
    }
}

#[cfg(all(test, feature = "sqlite"))]
mod integrity {
    use super::*;
    use rusqlite::Connection;

    fn fixture() -> Result<Connection, Error> {
        let mut db = Connection::open_in_memory()?;
        db.execute_batch(
            "PRAGMA foreign_keys=ON;
             CREATE TABLE editions(attempt_id BIGINT PRIMARY KEY);
             INSERT INTO editions VALUES (1),(2);",
        )?;
        db.execute_batch(SOURCE_SCHEMA)?;
        let tx = db.transaction()?;
        let rows = include_str!("../../../research/discovery/fixtures/sorting.utf8")
            .lines()
            .enumerate()
            .collect::<Vec<_>>();
        // The route arrives before its building. Only the committed relationships matter.
        for (position, row) in rows.into_iter().rev() {
            let (tag, fields) = row.split_once(';').unwrap();
            let columns = COLUMNS[tag.parse::<usize>().unwrap()];
            let values = fields.split(';').map(|s| (!s.is_empty()).then_some(s));
            let slots = columns
                .split(',')
                .map(|_| "?")
                .collect::<Vec<_>>()
                .join(",");
            tx.execute(
                &format!(
                    "INSERT INTO r{tag}(attempt_id,record_no,{columns}) VALUES (1,{},{slots})",
                    position + 1
                ),
                rusqlite::params_from_iter(values),
            )?;
        }
        tx.commit()?;
        Ok(db)
    }

    #[test]
    fn numeric_identity_and_edition_scoped_references_are_constraints() -> Result<(), Error> {
        let mut db = fixture()?;
        let insert = "INSERT INTO r06(attempt_id,record_no,hauskey,strid,hnr_coff) VALUES (?1,10,'00051','31','N')";
        assert!(db.execute(insert, [1]).is_err());
        let tx = db.transaction()?;
        tx.execute(insert, [2])?;
        // Street 31 exists only in edition 1, so a commit must fail.
        assert!(tx.commit().is_err());
        assert_eq!(
            db.query_row("SELECT COUNT(*) FROM r06", [], |row| row.get::<_, i64>(0))?,
            1
        );
        db.execute("DELETE FROM editions WHERE attempt_id=1", [])?;
        assert_eq!(
            db.query_row("SELECT COUNT(*) FROM r08", [], |row| row.get::<_, i64>(0))?,
            0
        );
        Ok(())
    }

    #[test]
    fn classifications_and_empty_optional_fields_fail_closed() -> Result<(), Error> {
        let db = fixture()?;
        for sql in [
            "UPDATE r01 SET sprachcode='9'",
            "UPDATE r01 SET sprachcode='1x'",
            "UPDATE r01 SET plz_zz='x0'",
            "UPDATE r06 SET hauskey='51x'",
            "UPDATE r08 SET aplz='x',bbz_plz='x'",
            "UPDATE r01 SET plz_typ='40',plz_coff='J'",
            "UPDATE r02 SET laufnummer='001000'",
            "UPDATE r04 SET str_ganzfach='N'",
            "UPDATE r05 SET strtyp='1'",
            "UPDATE r06 SET hnra=''",
            "UPDATE r07 SET gebtyp='3'",
        ] {
            assert!(db.execute(sql, []).is_err(), "{sql}");
        }
        db.execute("UPDATE r01 SET plz_typ='40',plz_coff=NULL", [])?;
        Ok(())
    }

    #[test]
    fn unresolved_codes_and_missing_mandatory_families_prevent_publication() -> Result<(), Error> {
        let mut db = fixture()?;
        for sql in [
            "DELETE FROM r08",
            "UPDATE r01 SET gplz='9999'",
            "UPDATE r01 SET briefz_durch='0'",
            "UPDATE r04 SET str_fach_onrp='99'",
            "UPDATE r06 SET fach_onrp='99'",
            "UPDATE r08 SET bbz_plz='123401'",
            "UPDATE r08 SET aplz='0',bbz_plz='123400'",
            "UPDATE r08 SET aplz='123401'",
        ] {
            let mut tx = Session::Sqlite(db.transaction()?);
            tx.batch(sql)?;
            assert!(
                matches!(validate_import(&mut tx, 1), Err(Error::Integrity(_))),
                "{sql}"
            );
        }
        Ok(())
    }

    #[test]
    fn distinguish_street_locality_routing_mismatch_and_zero_pair() -> Result<(), Error> {
        let mut db = fixture()?;
        let mut tx = Session::Sqlite(db.transaction()?);
        tx.batch("INSERT INTO r01(attempt_id,record_no,onrp,bfsnr,plz_typ,postleitzahl,plz_zz,gplz,ortbez18,ortbez27,kanton,sprachcode,gilt_ab_dat,plz_briefzust)
                  VALUES (1,10,'12','21','20','1234','01','1234','Town','Town','BE','1','20400229','123400');
                  UPDATE r08 SET aplz='123401';
                  INSERT INTO r06(attempt_id,record_no,hauskey,strid,hnr_coff,fach_onrp)
                  VALUES (1,11,'52','31','N','00'),(1,12,'53','31','J',NULL);
                  INSERT INTO r08(attempt_id,record_no,hauskey,aplz,bbz_plz,botenbez,etappen_nr,lauf_nr)
                  VALUES (1,13,'52','0','000000','0','0','0');")?;
        assert_eq!(validate_import(&mut tx, 1)?, 1);
        tx.commit()?;
        let mut tx = Session::Sqlite(db.transaction()?);
        assert_eq!(validate(&mut tx, 1)?, 1);
        let counts = tx.rows::<2>("SELECT rule,CAST(occurrences AS TEXT) FROM source_audit WHERE occurrences>0 ORDER BY rule",&[],9)?;
        assert_eq!(
            counts,
            [
                ["BUILDING_WITHOUT_ROUTE", "1"],
                ["HOUSE_DESIGNATION_MISSING", "2"],
                ["ROUTE_APLZ_DIFFERENT", "1"],
                ["ROUTE_CODES_ZERO", "1"],
                ["ZERO_AGGLOMERATION", "1"],
            ]
        );
        tx.batch("UPDATE source_audit SET occurrences=2 WHERE rule='ROUTE_CODES_ZERO'")?;
        assert!(matches!(validate(&mut tx, 1), Err(Error::Integrity(_))));
        Ok(())
    }
}
