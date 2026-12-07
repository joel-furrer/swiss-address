//! Stable public metadata and address match results for API v1.
use serde::{Deserialize, Serialize};

#[derive(Debug, Serialize, Deserialize)]
pub struct Edition {
    pub id: String,
    pub effective_date: String,
    pub code: String,
    pub records: u64,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Address {
    pub id: String,
    pub postcode: String,
    pub locality: String,
    pub street: String,
    pub house: String,
    pub canton: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Outcome {
    None,
    Unique,
    Multiple,
}

impl Outcome {
    /// Compute the outcome before applying the response's display limit.
    pub fn from_candidate_count(count: usize) -> Self {
        match count {
            0 => Self::None,
            1 => Self::Unique,
            _ => Self::Multiple,
        }
    }
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Matches {
    pub edition: Edition,
    pub outcome: Outcome,
    pub truncated: bool,
    pub addresses: Vec<Address>,
}
