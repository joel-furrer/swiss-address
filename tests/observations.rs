use swiss_address::{inspect, observations::EditionObservations};

#[test]
fn counts_row_local_exceptions_across_a_complete_delivery() {
    let rows = [
        "00;20440229;1",
        "02;11;001;2;2;Known;Known",
        "02;11;002;3;2;Other;Other",
        "03;21;Town;VD;00000",
        "03;22;Centre;VD;21",
        "06;51;31;;;J;N;",
        "06;52;31;;b;J;N;",
        "06;53;31;7;b;J;N;",
        "08;51;000000;0;0;0;0;",
        "08;52;123400;000000;0;0;0;",
        "08;53;0;123400;0;0;0;",
        "",
    ];
    let input = rows.join("\r\n");
    let report = inspect(input.as_bytes()).unwrap();
    assert_eq!(report.total(), 11);
    assert_eq!(
        report.observations,
        EditionObservations {
            undocumented_locality_aliases: 1,
            zero_agglomeration_codes: 1,
            buildings_without_house_designation: 1,
            buildings_with_suffix_only: 1,
            routes_with_both_postal_codes_zero: 1,
        }
    );
}
