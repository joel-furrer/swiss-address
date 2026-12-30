//! Public directory query types and route names.
pub mod response;
use serde::{Deserialize, Serialize};

#[derive(Debug, thiserror::Error)]
#[error("{0}")]
pub struct InputError(pub &'static str);

macro_rules! source_id {
    ($name:ident, $width:literal) => {
        #[derive(Deserialize, Serialize)]
        #[serde(try_from = "String")]
        pub struct $name(String);

        impl $name {
            pub fn as_str(&self) -> &str {
                &self.0
            }
        }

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

#[derive(Deserialize, Serialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Filters {
    pub postcode: String,
    pub locality: String,
    pub street: String,
    pub house: String,
    pub kind: String,
    pub prefix: String,
    pub version: Option<String>,
    pub locality_id: Option<LocalityId>,
    pub street_id: Option<StreetId>,
    pub house_id: Option<HouseId>,
    pub unnumbered: bool,
}

#[derive(Clone, Copy, PartialEq, Deserialize, Serialize)]
pub enum Operation {
    Ready,
    Edition,
    Suggest,
    Localities,
    Streets,
    Houses,
    Selection,
    Search,
    Validate,
}

impl Filters {
    pub fn validate(&mut self, operation: Operation) -> Result<(), InputError> {
        for (value, limit) in [
            (&mut self.locality, 80),
            (&mut self.street, 100),
            (&mut self.house, 24),
            (&mut self.prefix, 100),
        ] {
            if value.chars().any(char::is_control) || value.chars().count() > limit {
                return Err(InputError(
                    "Text exceeds its field limit or contains a control character.",
                ));
            }
            *value = value.trim().to_owned();
        }
        if !self.postcode.is_empty()
            && (self.postcode.len() != 4
                || self.postcode.starts_with('0')
                || !self.postcode.bytes().all(|b| b.is_ascii_digit()))
        {
            return Err(InputError("Enter a four-digit postal code."));
        }
        if self
            .version
            .as_ref()
            .is_some_and(|v| v.len() != 64 || !v.bytes().all(|b| b.is_ascii_hexdigit()))
        {
            return Err(InputError("Use the edition's SHA-256 identifier."));
        }
        if let Some(v) = self.version.as_mut() {
            v.make_ascii_lowercase();
        }
        if self.unnumbered && (operation != Operation::Houses || !self.prefix.is_empty()) {
            return Err(InputError(
                "Unnumbered lookup requires a selected street and an empty prefix.",
            ));
        }
        let has_ids =
            self.locality_id.is_some() || self.street_id.is_some() || self.house_id.is_some();
        let legacy_fields = !self.postcode.is_empty()
            || !self.locality.is_empty()
            || !self.street.is_empty()
            || !self.house.is_empty()
            || !self.kind.is_empty();
        if operation == Operation::Localities && legacy_fields {
            return Err(InputError("Enter a postal code or locality prefix."));
        }
        if has_ids
            || matches!(
                operation,
                Operation::Streets | Operation::Houses | Operation::Selection
            )
        {
            if self.version.is_none() || self.locality_id.is_none() {
                return Err(InputError(
                    "Select a postal locality and supply its edition.",
                ));
            }
            if legacy_fields {
                return Err(InputError("Use identifiers for a selected address."));
            }
            let valid = match operation {
                Operation::Search => self.house_id.is_none() && self.prefix.is_empty(),
                Operation::Streets => self.street_id.is_none() && self.house_id.is_none(),
                Operation::Houses => self.street_id.is_some() && self.house_id.is_none(),
                Operation::Selection => {
                    self.street_id.is_some() && self.house_id.is_some() && self.prefix.is_empty()
                }
                _ => false,
            };
            return if valid {
                Ok(())
            } else {
                Err(InputError("Invalid address selection."))
            };
        }
        if operation == Operation::Localities
            && (self.prefix.is_empty()
                || (self.prefix.bytes().all(|c| c.is_ascii_digit()) && self.prefix.len() > 4))
        {
            return Err(InputError(
                "Enter a locality name or up to four postcode digits.",
            ));
        }
        match operation {
            Operation::Suggest
                if !matches!(self.kind.as_str(), "locality" | "street")
                    || self.prefix.is_empty() =>
            {
                Err(InputError("Choose locality or street and enter a prefix."))
            }
            Operation::Suggest if self.kind == "street" && self.postcode.is_empty() => {
                Err(InputError("Enter a postal code for street suggestions."))
            }
            Operation::Search if self.postcode.is_empty() && self.locality.is_empty() => {
                Err(InputError("Enter a postal code or locality."))
            }
            Operation::Validate
                if self.locality.is_empty()
                    || self.postcode.is_empty()
                    || self.street.is_empty() =>
            {
                Err(InputError(
                    "Validation needs a postal code, locality and street.",
                ))
            }
            _ => Ok(()),
        }
    }
}

impl Operation {
    pub fn path(self) -> &'static str {
        match self {
            Self::Ready => "ready",
            Self::Suggest => "autocomplete",
            Self::Edition => "edition",
            Self::Search => "search",
            Self::Validate => "validate",
            Self::Localities => "localities",
            Self::Streets => "streets",
            Self::Houses => "houses",
            Self::Selection => "selection",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn endpoints_require_sufficient_input() {
        let mut f = Filters::default();
        assert!(f.validate(Operation::Validate).is_err());
        assert!(f.validate(Operation::Search).is_err());
        f.kind = "street".into();
        f.prefix = "Rue".into();
        assert!(f.validate(Operation::Suggest).is_err());
        f.postcode = "1000".into();
        assert!(f.validate(Operation::Suggest).is_ok());
        f.postcode = "１000".into();
        assert!(f.validate(Operation::Search).is_err());
    }
    #[test]
    fn scoped_routes_require_the_entire_pinned_parent_selection() {
        let mut f = Filters {
            version: Some("a".repeat(64)),
            locality_id: LocalityId::try_from("11".to_owned()).ok(),
            ..Filters::default()
        };
        assert!(f.validate(Operation::Streets).is_ok());
        assert!(f.validate(Operation::Houses).is_err());
        f.street_id = StreetId::try_from("31".to_owned()).ok();
        assert!(f.validate(Operation::Search).is_ok());
        assert!(f.validate(Operation::Houses).is_ok());
        assert!(f.validate(Operation::Selection).is_err());
        f.house_id = HouseId::try_from("51".to_owned()).ok();
        assert!(f.validate(Operation::Selection).is_ok());
        assert!(f.validate(Operation::Search).is_err());
        f.version = None;
        assert!(f.validate(Operation::Selection).is_err());
    }

    #[test]
    fn enforces_text_and_version_limits() {
        let mut f = Filters {
            postcode: "3000".into(),
            street: "A".repeat(101),
            ..Filters::default()
        };
        assert!(f.validate(Operation::Search).is_err());
        f.street = " Rue de l’École ".into();
        f.version = Some("x".repeat(64));
        assert!(f.validate(Operation::Search).is_err());
        f.version = Some("A".repeat(64));
        assert!(f.validate(Operation::Search).is_ok());
        assert_eq!(f.street, "Rue de l’École");
        assert_eq!(f.version, Some("a".repeat(64)));
    }
    #[test]
    fn every_scoped_query_requires_the_exact_parent_chain_and_edition() {
        use Operation::*;
        for operation in [
            Ready, Edition, Search, Validate, Suggest, Localities, Streets, Houses, Selection,
        ] {
            for mask in 1..8 {
                let mut filters = Filters {
                    locality_id: (mask & 1 != 0).then(|| LocalityId("01".into())),
                    street_id: (mask & 2 != 0).then(|| StreetId("02".into())),
                    house_id: (mask & 4 != 0).then(|| HouseId("03".into())),
                    ..Filters::default()
                };
                assert!(filters.validate(operation).is_err());
                filters.version = Some("b".repeat(64));
                let valid = matches!(
                    (operation, mask),
                    (Search, 1 | 3) | (Streets, 1) | (Houses, 3) | (Selection, 7)
                );
                assert_eq!(
                    filters.validate(operation).is_ok(),
                    valid,
                    "{} mask={mask}",
                    operation.path()
                );
                filters.postcode = "2500".into();
                assert!(filters.validate(operation).is_err());
            }
        }
    }

    #[test]
    fn unnumbered_and_numeric_prefixes_do_not_broaden_a_query() {
        for prefix in ["", " ", "12345"] {
            let mut filters = Filters {
                prefix: prefix.into(),
                ..Filters::default()
            };
            assert!(filters.validate(Operation::Localities).is_err());
        }
        let mut filters = Filters {
            version: Some("b".repeat(64)),
            locality_id: Some(LocalityId("1".into())),
            street_id: Some(StreetId("2".into())),
            unnumbered: true,
            ..Filters::default()
        };
        assert!(filters.validate(Operation::Houses).is_ok());
        assert!(filters.validate(Operation::Search).is_err());
        filters.prefix = "9".into();
        assert!(filters.validate(Operation::Houses).is_err());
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
