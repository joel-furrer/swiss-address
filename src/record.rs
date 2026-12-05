//! Edition-scoped identities and relationships in the sorting directory.
//! Each projection borrows the decoded row and retains its lexical field values.

use std::fmt;

use crate::RecordKind;
use crate::domain::{
    Building, BuildingId, DeliveryHeader, DomainError, PoBoxOffice, PostalLocalityId, StreetId,
    number, parse_building, parse_header, po_box_office, record_fields,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct MunicipalityId(u64);

impl MunicipalityId {
    pub fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct StreetAliasId(u64);

impl StreetAliasId {
    pub fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct BuildingAliasId(u64);

impl BuildingAliasId {
    pub fn get(self) -> u64 {
        self.0
    }
}

/// A sequence is unique only within its parent postal locality.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct LocalityAliasId {
    pub locality: PostalLocalityId,
    sequence: u16,
}

impl LocalityAliasId {
    /// The guide reserves sequence values 1 through 999.
    pub fn sequence(self) -> u16 {
        self.sequence
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LocalityDesignation<'a> {
    /// BEZTYP 2 is permitted in a postal address.
    Addressable,
    /// Includes the observed type 3. Its postal use is unspecified.
    Undocumented(&'a str),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Agglomeration {
    Missing,
    Zero,
    /// References can remain unresolved even in a complete delivery.
    Centre(MunicipalityId),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DistrictPostalCode<'a> {
    /// A numerically zero BBZ-PLZ selects sorting by addressing locality.
    ZeroSentinel,
    Code(&'a str),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecordProjection<'a> {
    Header(DeliveryHeader<'a>),
    Locality {
        id: PostalLocalityId,
        municipality: MunicipalityId,
        postal_code: &'a str,
        supplement: &'a str,
        base_postal_code: &'a str,
        delivery_office: Option<PostalLocalityId>,
        delivery_office_postal_code: &'a str,
    },
    LocalityAlias {
        id: LocalityAliasId,
        designation: LocalityDesignation<'a>,
    },
    Municipality {
        id: MunicipalityId,
        agglomeration: Agglomeration,
    },
    Street {
        id: StreetId,
        locality: PostalLocalityId,
        po_box_office: PoBoxOffice,
    },
    StreetAlias {
        id: StreetAliasId,
        street: StreetId,
    },
    Building(Building<'a>),
    BuildingAlias {
        id: BuildingAliasId,
        building: BuildingId,
    },
    DeliveryRoute {
        building: BuildingId,
        /// The guide gives no zero-sentinel semantics for APLZ.
        addressing_postal_code: &'a str,
        district_postal_code: DistrictPostalCode<'a>,
    },
}

pub struct DirectoryRecord<'a> {
    fields: Vec<&'a str>,
    projection: RecordProjection<'a>,
}

impl fmt::Debug for DirectoryRecord<'_> {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("DirectoryRecord")
            .field("kind", &self.kind())
            .field("field_count", &self.fields.len())
            .finish_non_exhaustive()
    }
}

impl<'a> DirectoryRecord<'a> {
    pub fn kind(&self) -> RecordKind {
        match self.projection {
            RecordProjection::Header(_) => RecordKind::Header,
            RecordProjection::Locality { .. } => RecordKind::Locality,
            RecordProjection::LocalityAlias { .. } => RecordKind::LocalityAlias,
            RecordProjection::Municipality { .. } => RecordKind::Municipality,
            RecordProjection::Street { .. } => RecordKind::Street,
            RecordProjection::StreetAlias { .. } => RecordKind::StreetAlias,
            RecordProjection::Building(_) => RecordKind::Building,
            RecordProjection::BuildingAlias { .. } => RecordKind::BuildingAlias,
            RecordProjection::DeliveryRoute { .. } => RecordKind::DeliveryRoute,
        }
    }

    /// All decoded fields in wire order, including REC_ART and trailing empty fields.
    pub fn fields(&self) -> &[&'a str] {
        &self.fields
    }

    pub fn projection(&self) -> RecordProjection<'a> {
        self.projection
    }
}

/// Called after schema validation. Keep record arity checked at destructuring
/// so a change to the dictionary cannot turn a malformed row into a panic.
pub(crate) fn parse_record<'a>(
    kind: RecordKind,
    fields: Vec<&'a str>,
) -> Result<DirectoryRecord<'a>, DomainError> {
    let projection = match kind {
        RecordKind::Header => RecordProjection::Header(parse_header(&fields)?),
        RecordKind::Locality => {
            let [
                _,
                id,
                municipality,
                _,
                postal_code,
                supplement,
                base_postal_code,
                _,
                _,
                _,
                _,
                _,
                office,
                _,
                delivery_office_postal_code,
                _,
            ] = record_fields(&fields, kind.tag())?;
            let delivery_office = if office.is_empty() {
                None
            } else {
                Some(PostalLocalityId(number("BRIEFZ_DURCH", office, 10)?))
            };
            RecordProjection::Locality {
                id: PostalLocalityId(number("ONRP", id, 10)?),
                municipality: MunicipalityId(number("BFSNR", municipality, 10)?),
                postal_code,
                supplement,
                base_postal_code,
                delivery_office,
                delivery_office_postal_code,
            }
        }
        RecordKind::LocalityAlias => {
            let [_, parent, sequence, designation, _, _, _] = record_fields(&fields, kind.tag())?;
            let sequence = sequence
                .parse::<u16>()
                .ok()
                .filter(|value| (1..=999).contains(value))
                .ok_or(DomainError::InvalidField {
                    field: "LAUFNUMMER",
                    reason: "requires a sequence between 1 and 999",
                })?;
            RecordProjection::LocalityAlias {
                id: LocalityAliasId {
                    locality: PostalLocalityId(number("ONRP", parent, 10)?),
                    sequence,
                },
                designation: match designation {
                    "2" => LocalityDesignation::Addressable,
                    value => LocalityDesignation::Undocumented(value),
                },
            }
        }
        RecordKind::Municipality => {
            let [_, id, _, _, centre] = record_fields(&fields, kind.tag())?;
            let agglomeration = if centre.is_empty() {
                Agglomeration::Missing
            } else {
                match number("AGGLONR", centre, 5)? {
                    0 => Agglomeration::Zero,
                    value => Agglomeration::Centre(MunicipalityId(value)),
                }
            };
            RecordProjection::Municipality {
                id: MunicipalityId(number("BFSNR", id, 10)?),
                agglomeration,
            }
        }
        RecordKind::Street => {
            let [_, id, parent, _, _, _, _, _, _, _, _, office] =
                record_fields(&fields, kind.tag())?;
            RecordProjection::Street {
                id: StreetId(number("STRID", id, 13)?),
                locality: PostalLocalityId(number("ONRP", parent, 10)?),
                po_box_office: po_box_office("STR_FACH_ONRP", office)?,
            }
        }
        RecordKind::StreetAlias => {
            let [_, id, parent, _, _, _, _, _, _, _] = record_fields(&fields, kind.tag())?;
            RecordProjection::StreetAlias {
                id: StreetAliasId(number("STRID_ALT", id, 13)?),
                street: StreetId(number("STRID", parent, 13)?),
            }
        }
        RecordKind::Building => RecordProjection::Building(parse_building(&fields)?),
        RecordKind::BuildingAlias => {
            let [_, id, parent, _, _] = record_fields(&fields, kind.tag())?;
            RecordProjection::BuildingAlias {
                id: BuildingAliasId(number("HAUSKEY_ALT", id, 13)?),
                building: BuildingId(number("HAUSKEY", parent, 13)?),
            }
        }
        RecordKind::DeliveryRoute => {
            let [_, parent, addressing_postal_code, district, _, _, _, _] =
                record_fields(&fields, kind.tag())?;
            let district_postal_code = match number("BBZ-PLZ", district, 6)? {
                0 => DistrictPostalCode::ZeroSentinel,
                _ => DistrictPostalCode::Code(district),
            };
            RecordProjection::DeliveryRoute {
                building: BuildingId(number("HAUSKEY", parent, 13)?),
                addressing_postal_code,
                district_postal_code,
            }
        }
    };
    Ok(DirectoryRecord { fields, projection })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::schema::SortingSchema;

    fn fixture(kind: RecordKind) -> Vec<&'static str> {
        include_str!("../research/discovery/fixtures/sorting.utf8")
            .lines()
            .find(|row| row.split(';').next() == Some(kind.tag()))
            .unwrap()
            .split(';')
            .collect()
    }

    fn project(kind: RecordKind, fields: Vec<&str>) -> RecordProjection<'_> {
        SortingSchema::load()
            .unwrap()
            .validate(kind, &fields)
            .unwrap();
        parse_record(kind, fields).unwrap().projection()
    }

    #[test]
    fn every_kind_retains_its_complete_lexical_row() {
        for kind in RecordKind::ALL {
            let fields = fixture(kind);
            let row = parse_record(kind, fields.clone()).unwrap();
            assert_eq!(row.kind(), kind);
            assert_eq!(row.fields(), fields);
        }
    }

    #[test]
    fn fixture_exposes_edition_scoped_identity_and_links() {
        let locality = PostalLocalityId(11);
        let municipality = MunicipalityId(21);
        let street = StreetId(31);
        let building = BuildingId(51);
        let expected = [
            RecordProjection::Header(parse_header(&fixture(RecordKind::Header)).unwrap()),
            RecordProjection::Locality {
                id: locality,
                municipality,
                postal_code: "1234",
                supplement: "00",
                base_postal_code: "1234",
                delivery_office: Some(locality),
                delivery_office_postal_code: "123400",
            },
            RecordProjection::LocalityAlias {
                id: LocalityAliasId {
                    locality,
                    sequence: 1,
                },
                designation: LocalityDesignation::Addressable,
            },
            RecordProjection::Municipality {
                id: municipality,
                agglomeration: Agglomeration::Zero,
            },
            RecordProjection::Street {
                id: street,
                locality,
                po_box_office: PoBoxOffice::Missing,
            },
            RecordProjection::StreetAlias {
                id: StreetAliasId(41),
                street,
            },
            RecordProjection::Building(parse_building(&fixture(RecordKind::Building)).unwrap()),
            RecordProjection::BuildingAlias {
                id: BuildingAliasId(61),
                building,
            },
            RecordProjection::DeliveryRoute {
                building,
                addressing_postal_code: "123400",
                district_postal_code: DistrictPostalCode::ZeroSentinel,
            },
        ];
        for (kind, expected) in RecordKind::ALL.into_iter().zip(expected) {
            assert_eq!(project(kind, fixture(kind)), expected);
        }
    }

    #[test]
    fn missing_office_is_distinct_from_an_undocumented_zero_reference() {
        for (text, expected) in [("", None), ("00", Some(PostalLocalityId(0)))] {
            let mut fields = fixture(RecordKind::Locality);
            fields[12] = text;
            let RecordProjection::Locality {
                delivery_office, ..
            } = project(RecordKind::Locality, fields)
            else {
                panic!("expected locality")
            };
            assert_eq!(delivery_office, expected);
        }
    }

    #[test]
    fn padded_keys_and_undocumented_alias_types_survive() {
        let fields = vec!["02", "0000000011", "000999", "3", "1", "Example", "Example"];
        let row = parse_record(RecordKind::LocalityAlias, fields).unwrap();
        assert_eq!(row.fields()[2], "000999");
        assert_eq!(
            row.projection(),
            RecordProjection::LocalityAlias {
                id: LocalityAliasId {
                    locality: PostalLocalityId(11),
                    sequence: 999
                },
                designation: LocalityDesignation::Undocumented("3"),
            }
        );
        assert!(!format!("{row:?}").contains("Example"));
        for sequence in ["000", "1000", "999999"] {
            let mut invalid = fixture(RecordKind::LocalityAlias);
            invalid[2] = sequence;
            assert!(matches!(
                parse_record(RecordKind::LocalityAlias, invalid),
                Err(DomainError::InvalidField {
                    field: "LAUFNUMMER",
                    ..
                })
            ));
        }
    }

    #[test]
    fn zero_missing_and_nonzero_relationships_are_field_specific() {
        for (centre, expected) in [
            ("", Agglomeration::Missing),
            ("00000", Agglomeration::Zero),
            ("0042", Agglomeration::Centre(MunicipalityId(42))),
        ] {
            let mut fields = fixture(RecordKind::Municipality);
            fields[4] = centre;
            let RecordProjection::Municipality { agglomeration, .. } =
                project(RecordKind::Municipality, fields)
            else {
                panic!("expected municipality")
            };
            assert_eq!(agglomeration, expected);
        }
        for (office, expected) in [
            ("", PoBoxOffice::Missing),
            ("000", PoBoxOffice::ZeroSentinel),
            ("0042", PoBoxOffice::Locality(PostalLocalityId(42))),
        ] {
            let mut fields = fixture(RecordKind::Street);
            fields[11] = office;
            let RecordProjection::Street { po_box_office, .. } =
                project(RecordKind::Street, fields)
            else {
                panic!("expected street")
            };
            assert_eq!(po_box_office, expected);
            let mut fields = fixture(RecordKind::Building);
            fields[7] = office;
            let RecordProjection::Building(building) = project(RecordKind::Building, fields) else {
                panic!("expected building")
            };
            assert_eq!(building.po_box_office, expected);
        }
        for (district, expected) in [
            ("0", DistrictPostalCode::ZeroSentinel),
            ("012300", DistrictPostalCode::Code("012300")),
        ] {
            let mut fields = fixture(RecordKind::DeliveryRoute);
            fields[2] = "000000";
            fields[3] = district;
            let RecordProjection::DeliveryRoute {
                addressing_postal_code,
                district_postal_code,
                ..
            } = project(RecordKind::DeliveryRoute, fields)
            else {
                panic!("expected delivery route")
            };
            assert_eq!(addressing_postal_code, "000000");
            assert_eq!(district_postal_code, expected);
        }
    }
}
