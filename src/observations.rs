//! Edition audit counts that can be determined from one validated row.
use std::fmt;

use crate::record::{Agglomeration, DistrictPostalCode, LocalityDesignation, RecordProjection};

#[derive(Debug, Default, Eq, PartialEq)]
pub struct EditionObservations {
    pub undocumented_locality_aliases: u64,
    pub zero_agglomeration_codes: u64,
    pub buildings_without_house_designation: u64,
    pub buildings_with_suffix_only: u64,
    pub routes_with_both_postal_codes_zero: u64,
}

impl EditionObservations {
    pub(crate) fn observe(&mut self, row: RecordProjection<'_>) {
        // Each counter advances at most once per row. SortingReader bounds the row number.
        match row {
            RecordProjection::LocalityAlias {
                designation: LocalityDesignation::Undocumented(_),
                ..
            } => self.undocumented_locality_aliases += 1,
            RecordProjection::Municipality {
                agglomeration: Agglomeration::Zero,
                ..
            } => self.zero_agglomeration_codes += 1,
            RecordProjection::Building(building) if building.house_number.is_none() => {
                if building.house_number_suffix.is_some() {
                    self.buildings_with_suffix_only += 1;
                } else {
                    self.buildings_without_house_designation += 1;
                }
            }
            RecordProjection::DeliveryRoute {
                addressing_postal_code,
                district_postal_code: DistrictPostalCode::ZeroSentinel,
                ..
            } if addressing_postal_code.bytes().all(|b| b == b'0') => {
                self.routes_with_both_postal_codes_zero += 1;
            }
            _ => {}
        }
    }
}

impl fmt::Display for EditionObservations {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(
            f,
            "undocumented_locality_aliases={}",
            self.undocumented_locality_aliases
        )?;
        writeln!(
            f,
            "zero_agglomeration_codes={}",
            self.zero_agglomeration_codes
        )?;
        writeln!(
            f,
            "buildings_without_house_designation={}",
            self.buildings_without_house_designation
        )?;
        writeln!(
            f,
            "buildings_with_suffix_only={}",
            self.buildings_with_suffix_only
        )?;
        writeln!(
            f,
            "routes_with_both_postal_codes_zero={}",
            self.routes_with_both_postal_codes_zero
        )
    }
}
