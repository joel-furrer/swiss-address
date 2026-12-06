//! Field types for NEW_HEA and NEW_GEB in the Swiss Post sorting directory.
use thiserror::Error;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum DomainError {
    #[error("record {tag} requires {expected} fields, received {actual}")]
    FieldCount {
        tag: &'static str,
        expected: usize,
        actual: usize,
    },
    #[error("REC_ART must be {expected}")]
    RecordType { expected: &'static str },
    #[error("{field} {reason}")]
    InvalidField {
        field: &'static str,
        reason: &'static str,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EffectiveDate<'a>(&'a str);

impl<'a> EffectiveDate<'a> {
    pub fn as_str(self) -> &'a str {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DeliveryHeader<'a> {
    pub effective_date: EffectiveDate<'a>,
    pub edition_code: &'a str,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct BuildingId(pub(crate) u64);

impl BuildingId {
    pub fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct StreetId(pub(crate) u64);

impl StreetId {
    pub fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct PostalLocalityId(pub(crate) u64);

impl PostalLocalityId {
    pub fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PoBoxOffice {
    Missing,
    ZeroSentinel,
    Locality(PostalLocalityId),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Building<'a> {
    pub id: BuildingId,
    pub street_id: StreetId,
    pub house_number: Option<&'a str>,
    pub house_number_suffix: Option<&'a str>,
    pub house_number_is_official: bool,
    pub all_mail_to_po_box: Option<bool>,
    pub po_box_office: PoBoxOffice,
}

pub(crate) fn record_fields<'a, const N: usize>(
    fields: &[&'a str],
    tag: &'static str,
) -> Result<[&'a str; N], DomainError> {
    let record: [&str; N] = fields.try_into().map_err(|_| DomainError::FieldCount {
        tag,
        expected: N,
        actual: fields.len(),
    })?;
    if record.first() != Some(&tag) {
        return Err(DomainError::RecordType { expected: tag });
    }
    Ok(record)
}

pub(crate) fn number(field: &'static str, text: &str, width: usize) -> Result<u64, DomainError> {
    let error = DomainError::InvalidField {
        field,
        reason: "requires ASCII digits within the specified width",
    };
    if text.len() > width || !text.bytes().all(|b| b.is_ascii_digit()) {
        return Err(error);
    }
    text.parse().map_err(|_| error)
}

pub(crate) fn effective_date(text: &str) -> Result<EffectiveDate<'_>, DomainError> {
    let value = number("VDAT", text, 8)?;
    let year = value / 10000;
    let month = value / 100 % 100;
    let day = value % 100;
    let leap_year =
        year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400));
    let days = match month {
        4 | 6 | 9 | 11 => 30,
        2 if leap_year => 29,
        2 => 28,
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        _ => 0,
    };
    if text.len() != 8 || year == 0 || !(1..=days).contains(&day) {
        return Err(DomainError::InvalidField {
            field: "VDAT",
            reason: "requires a valid YYYYMMDD date",
        });
    }
    Ok(EffectiveDate(text))
}

pub fn parse_header<'a>(fields: &[&'a str]) -> Result<DeliveryHeader<'a>, DomainError> {
    let [_, date, edition_code] = record_fields(fields, "00")?;
    let effective_date = effective_date(date)?;
    number("ZCODE", edition_code, 6)?;
    Ok(DeliveryHeader {
        effective_date,
        edition_code,
    })
}

pub(crate) fn flag(field: &'static str, value: &str) -> Result<bool, DomainError> {
    match value {
        "J" => Ok(true),
        "N" => Ok(false),
        _ => Err(DomainError::InvalidField {
            field,
            reason: "requires J or N",
        }),
    }
}

pub(crate) fn po_box_office(field: &'static str, text: &str) -> Result<PoBoxOffice, DomainError> {
    if text.is_empty() {
        return Ok(PoBoxOffice::Missing);
    }
    Ok(match number(field, text, 10)? {
        0 => PoBoxOffice::ZeroSentinel,
        id => PoBoxOffice::Locality(PostalLocalityId(id)),
    })
}

pub fn parse_building<'a>(fields: &[&'a str]) -> Result<Building<'a>, DomainError> {
    let [_, key, street, house, suffix, official, po_box, office] = record_fields(fields, "06")?;
    let id = BuildingId(number("HAUSKEY", key, 13)?);
    let street_id = StreetId(number("STRID", street, 13)?);
    if !house.is_empty() {
        number("HNR", house, 4)?;
    }
    if suffix.chars().count() > 6 {
        return Err(DomainError::InvalidField {
            field: "HNRA",
            reason: "exceeds six characters",
        });
    }
    let house_number_is_official = flag("HNR_COFF", official)?;
    let all_mail_to_po_box = match po_box {
        "" => None,
        value => Some(flag("GANZFACH", value)?),
    };
    let po_box_office = po_box_office("FACH_ONRP", office)?;
    Ok(Building {
        id,
        street_id,
        house_number: (!house.is_empty()).then_some(house),
        house_number_suffix: (!suffix.is_empty()).then_some(suffix),
        house_number_is_official,
        all_mail_to_po_box,
        po_box_office,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn delivery_preserves_date_and_edition_code() {
        for date in ["00010101", "20000229", "20961231"] {
            let header = parse_header(&["00", date, "000007"]).unwrap();
            assert_eq!(header.effective_date.as_str(), date);
            assert_eq!(header.edition_code, "000007");
        }
    }

    #[test]
    fn invalid_calendar_dates_and_codes_name_the_field() {
        for date in [
            "19000229",
            "20240230",
            "20260431",
            "20260001",
            "20261301",
            "20261000",
            "00000101",
            "1230101",
            "2026-101",
            "２０２６１００１",
        ] {
            assert!(matches!(
                parse_header(&["00", date, "1"]),
                Err(DomainError::InvalidField { field: "VDAT", .. })
            ));
        }
        for code in ["", "+1", " 1", "1234567"] {
            assert!(matches!(
                parse_header(&["00", "20961231", code]),
                Err(DomainError::InvalidField { field: "ZCODE", .. })
            ));
        }
    }

    #[test]
    fn checks_record_identity_and_arity_before_reading_fields() {
        assert!(matches!(
            parse_header(&[]),
            Err(DomainError::FieldCount {
                expected: 3,
                actual: 0,
                ..
            })
        ));
        assert!(matches!(
            parse_header(&["06", "", ""]),
            Err(DomainError::RecordType { expected: "00" })
        ));
        assert!(matches!(
            parse_building(&["06"; 9]),
            Err(DomainError::FieldCount {
                expected: 8,
                actual: 9,
                ..
            })
        ));
        assert!(matches!(
            parse_building(&["07"; 8]),
            Err(DomainError::RecordType { expected: "06" })
        ));
    }

    #[test]
    fn building_retains_designation_and_typed_keys() {
        let building =
            parse_building(&["06", "9999999999999", "13", "0007", "Éb", "J", "N", ""]).unwrap();
        assert_eq!(building.id, BuildingId(9_999_999_999_999));
        assert_eq!(building.street_id, StreetId(13));
        assert_eq!(building.house_number, Some("0007"));
        assert_eq!(building.house_number_suffix, Some("Éb"));
        assert!(building.house_number_is_official);
        assert_eq!(building.all_mail_to_po_box, Some(false));
        assert_eq!(building.po_box_office, PoBoxOffice::Missing);
    }

    #[test]
    fn absent_house_and_office_zero_are_distinguishable() {
        let building = parse_building(&["06", "1", "2", "", "", "N", "", "0000"]).unwrap();
        assert_eq!(building.house_number, None);
        assert_eq!(building.house_number_suffix, None);
        assert!(!building.house_number_is_official);
        assert_eq!(building.all_mail_to_po_box, None);
        assert_eq!(building.po_box_office, PoBoxOffice::ZeroSentinel);
        let named =
            parse_building(&["06", "1", "2", "", "ÜÜÜÜÜÜ", "N", "J", "9999999999"]).unwrap();
        assert_eq!(named.all_mail_to_po_box, Some(true));
        assert_eq!(
            named.po_box_office,
            PoBoxOffice::Locality(PostalLocalityId(9_999_999_999))
        );
    }

    #[test]
    fn building_field_errors_identify_the_column() {
        for (index, invalid, expected_field) in [
            (1, "", "HAUSKEY"),
            (1, "10000000000000", "HAUSKEY"),
            (2, "１２", "STRID"),
            (3, "00100", "HNR"),
            (3, "-1", "HNR"),
            (4, "1234567", "HNRA"),
            (5, "", "HNR_COFF"),
            (6, "j", "GANZFACH"),
            (7, "10000000000", "FACH_ONRP"),
        ] {
            let mut fields = ["06", "1", "2", "", "", "N", "", ""];
            fields[index] = invalid;
            assert!(
                matches!(parse_building(&fields), Err(DomainError::InvalidField { field, .. }) if field == expected_field)
            );
        }
    }
}
