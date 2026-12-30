-- Enforce decimal syntax explicitly. SQLite casts accept numeric prefixes.
-- Calendar checks and the independent field comparison run before publication.
-- Store the decoded fields unchanged. Empty optional fields become SQL NULL.
-- Generate numeric keys so e.g. '07' and '7' cannot identify different objects.
-- A valid delivery can place the referenced object later in the stream.
CREATE TABLE r00 (
    attempt_id BIGINT NOT NULL PRIMARY KEY REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no = 1),
    vdat TEXT NOT NULL CHECK (length(vdat) = 8)
        CHECK (ltrim(vdat,'0123456789')=''),
    zcode TEXT NOT NULL CHECK (length(zcode) BETWEEN 1 AND 6)
        CHECK (ltrim(zcode,'0123456789')='')
);

CREATE TABLE r03 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    bfsnr TEXT NOT NULL CHECK (length(bfsnr) BETWEEN 1 AND 10)
        CHECK (ltrim(bfsnr,'0123456789')=''),
    gemeindename TEXT NOT NULL CHECK (length(gemeindename) BETWEEN 1 AND 30),
    kanton TEXT NOT NULL CHECK (length(kanton) BETWEEN 1 AND 2),
    agglonr TEXT CHECK (length(agglonr) BETWEEN 1 AND 5)
        CHECK (ltrim(agglonr,'0123456789')=''),
    k_bfsnr BIGINT GENERATED ALWAYS AS (CAST(bfsnr AS BIGINT)) STORED,
    k_agglonr BIGINT GENERATED ALWAYS AS (CAST(agglonr AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_bfsnr)
);

CREATE TABLE r01 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    onrp TEXT NOT NULL CHECK (length(onrp) BETWEEN 1 AND 10)
        CHECK (ltrim(onrp,'0123456789')=''),
    bfsnr TEXT NOT NULL CHECK (length(bfsnr) BETWEEN 1 AND 10)
        CHECK (ltrim(bfsnr,'0123456789')=''),
    plz_typ TEXT NOT NULL CHECK (plz_typ IN ('10','20','30','40','80')),
    postleitzahl TEXT NOT NULL CHECK (length(postleitzahl) = 4 AND CAST(postleitzahl AS BIGINT) BETWEEN 1000 AND 9999)
        CHECK (ltrim(postleitzahl,'0123456789')=''),
    plz_zz TEXT NOT NULL CHECK (length(plz_zz) = 2)
        CHECK (ltrim(plz_zz,'0123456789')=''),
    gplz TEXT NOT NULL CHECK (length(gplz) = 4)
        CHECK (ltrim(gplz,'0123456789')=''),
    ortbez18 TEXT NOT NULL CHECK (length(ortbez18) BETWEEN 1 AND 18),
    ortbez27 TEXT NOT NULL CHECK (length(ortbez27) BETWEEN 1 AND 27),
    kanton TEXT NOT NULL CHECK (length(kanton) BETWEEN 1 AND 2),
    sprachcode TEXT NOT NULL CHECK (length(sprachcode) BETWEEN 1 AND 2 AND CAST(sprachcode AS BIGINT) BETWEEN 1 AND 4)
        CHECK (ltrim(sprachcode,'0123456789')=''),
    sprachcode_abw TEXT CHECK (length(sprachcode_abw) BETWEEN 1 AND 2 AND CAST(sprachcode_abw AS BIGINT) BETWEEN 1 AND 4)
        CHECK (ltrim(sprachcode_abw,'0123456789')=''),
    briefz_durch TEXT CHECK (length(briefz_durch) BETWEEN 1 AND 10)
        CHECK (ltrim(briefz_durch,'0123456789')=''),
    gilt_ab_dat TEXT NOT NULL CHECK (length(gilt_ab_dat) = 8)
        CHECK (ltrim(gilt_ab_dat,'0123456789')=''),
    plz_briefzust TEXT NOT NULL CHECK (length(plz_briefzust) = 6)
        CHECK (ltrim(plz_briefzust,'0123456789')=''),
    plz_coff TEXT CHECK (plz_coff IS NULL OR (plz_coff IN ('J','N') AND plz_typ IN ('10','20'))),
    k_onrp BIGINT GENERATED ALWAYS AS (CAST(onrp AS BIGINT)) STORED,
    k_bfsnr BIGINT GENERATED ALWAYS AS (CAST(bfsnr AS BIGINT)) STORED,
    k_briefz_durch BIGINT GENERATED ALWAYS AS (CAST(briefz_durch AS BIGINT)) STORED,
    postal6 TEXT GENERATED ALWAYS AS (postleitzahl || plz_zz) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_onrp),
    UNIQUE (attempt_id,postleitzahl,plz_zz),
    UNIQUE (attempt_id,postal6),
    FOREIGN KEY (attempt_id,k_bfsnr) REFERENCES r03(attempt_id,k_bfsnr) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY (attempt_id,plz_briefzust) REFERENCES r01(attempt_id,postal6) DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX locality_municipality ON r01(attempt_id,k_bfsnr);
CREATE INDEX locality_office ON r01(attempt_id,plz_briefzust);

CREATE TABLE r02 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    onrp TEXT NOT NULL CHECK (length(onrp) BETWEEN 1 AND 10)
        CHECK (ltrim(onrp,'0123456789')=''),
    laufnummer TEXT NOT NULL CHECK (length(laufnummer) BETWEEN 1 AND 6)
        CHECK (ltrim(laufnummer,'0123456789')=''),
    beztyp TEXT NOT NULL CHECK (length(beztyp) = 1)
        CHECK (ltrim(beztyp,'0123456789')=''),
    sprachcode TEXT NOT NULL CHECK (length(sprachcode) BETWEEN 1 AND 2 AND CAST(sprachcode AS BIGINT) BETWEEN 1 AND 4)
        CHECK (ltrim(sprachcode,'0123456789')=''),
    ortbez18 TEXT NOT NULL CHECK (length(ortbez18) BETWEEN 1 AND 18),
    ortbez27 TEXT NOT NULL CHECK (length(ortbez27) BETWEEN 1 AND 27),
    k_onrp BIGINT GENERATED ALWAYS AS (CAST(onrp AS BIGINT)) STORED,
    k_laufnummer BIGINT GENERATED ALWAYS AS (CAST(laufnummer AS BIGINT)) STORED CHECK (k_laufnummer BETWEEN 1 AND 999),
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_onrp,k_laufnummer),
    FOREIGN KEY (attempt_id,k_onrp) REFERENCES r01(attempt_id,k_onrp) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE r04 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    strid TEXT NOT NULL CHECK (length(strid) BETWEEN 1 AND 13)
        CHECK (ltrim(strid,'0123456789')=''),
    onrp TEXT NOT NULL CHECK (length(onrp) BETWEEN 1 AND 10)
        CHECK (ltrim(onrp,'0123456789')=''),
    strbezk TEXT NOT NULL CHECK (length(strbezk) BETWEEN 1 AND 35),
    strbezl TEXT NOT NULL CHECK (length(strbezl) BETWEEN 1 AND 60),
    strbez2k TEXT NOT NULL CHECK (length(strbez2k) BETWEEN 1 AND 35),
    strbez2l TEXT NOT NULL CHECK (length(strbez2l) BETWEEN 1 AND 60),
    str_lok_typ TEXT NOT NULL CHECK (length(str_lok_typ) BETWEEN 1 AND 2 AND CAST(str_lok_typ AS BIGINT) IN (1,2))
        CHECK (ltrim(str_lok_typ,'0123456789')=''),
    strbez_spc TEXT NOT NULL CHECK (length(strbez_spc) BETWEEN 1 AND 2 AND CAST(strbez_spc AS BIGINT) BETWEEN 1 AND 4)
        CHECK (ltrim(strbez_spc,'0123456789')=''),
    strbez_coff TEXT NOT NULL CHECK (strbez_coff IN ('J','N')),
    str_ganzfach TEXT CHECK (str_ganzfach IS NULL OR (str_ganzfach IN ('J','N') AND CAST(str_lok_typ AS BIGINT) = 2)),
    str_fach_onrp TEXT CHECK (length(str_fach_onrp) BETWEEN 1 AND 10)
        CHECK (ltrim(str_fach_onrp,'0123456789')=''),
    k_strid BIGINT GENERATED ALWAYS AS (CAST(strid AS BIGINT)) STORED,
    k_onrp BIGINT GENERATED ALWAYS AS (CAST(onrp AS BIGINT)) STORED,
    k_str_fach_onrp BIGINT GENERATED ALWAYS AS (CAST(str_fach_onrp AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_strid),
    FOREIGN KEY (attempt_id,k_onrp) REFERENCES r01(attempt_id,k_onrp) DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX street_by_locality ON r04(attempt_id,k_onrp,strbezl,k_strid);

CREATE TABLE r05 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    strid_alt TEXT NOT NULL CHECK (length(strid_alt) BETWEEN 1 AND 13)
        CHECK (ltrim(strid_alt,'0123456789')=''),
    strid TEXT NOT NULL CHECK (length(strid) BETWEEN 1 AND 13)
        CHECK (ltrim(strid,'0123456789')=''),
    strtyp TEXT NOT NULL CHECK (length(strtyp) BETWEEN 1 AND 2 AND CAST(strtyp AS BIGINT) IN (2,3,4))
        CHECK (ltrim(strtyp,'0123456789')=''),
    strbezak TEXT NOT NULL CHECK (length(strbezak) BETWEEN 1 AND 35),
    strbezal TEXT NOT NULL CHECK (length(strbezal) BETWEEN 1 AND 60),
    strbeza2k TEXT NOT NULL CHECK (length(strbeza2k) BETWEEN 1 AND 35),
    strbeza2l TEXT NOT NULL CHECK (length(strbeza2l) BETWEEN 1 AND 60),
    str_lok_typ TEXT NOT NULL CHECK (length(str_lok_typ) BETWEEN 1 AND 2 AND CAST(str_lok_typ AS BIGINT) IN (1,2))
        CHECK (ltrim(str_lok_typ,'0123456789')=''),
    strbez_spc TEXT NOT NULL CHECK (length(strbez_spc) BETWEEN 1 AND 2 AND CAST(strbez_spc AS BIGINT) BETWEEN 1 AND 4)
        CHECK (ltrim(strbez_spc,'0123456789')=''),
    k_strid_alt BIGINT GENERATED ALWAYS AS (CAST(strid_alt AS BIGINT)) STORED,
    k_strid BIGINT GENERATED ALWAYS AS (CAST(strid AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_strid_alt),
    FOREIGN KEY (attempt_id,k_strid) REFERENCES r04(attempt_id,k_strid) DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX aliases_by_street ON r05(attempt_id,k_strid);

CREATE TABLE r06 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    hauskey TEXT NOT NULL CHECK (length(hauskey) BETWEEN 1 AND 13)
        CHECK (ltrim(hauskey,'0123456789')=''),
    strid TEXT NOT NULL CHECK (length(strid) BETWEEN 1 AND 13)
        CHECK (ltrim(strid,'0123456789')=''),
    hnr TEXT CHECK (length(hnr) BETWEEN 1 AND 4)
        CHECK (ltrim(hnr,'0123456789')=''),
    hnra TEXT CHECK (length(hnra) BETWEEN 1 AND 6),
    hnr_coff TEXT NOT NULL CHECK (hnr_coff IN ('J','N')),
    ganzfach TEXT CHECK (ganzfach IN ('J','N')),
    fach_onrp TEXT CHECK (length(fach_onrp) BETWEEN 1 AND 10)
        CHECK (ltrim(fach_onrp,'0123456789')=''),
    k_hauskey BIGINT GENERATED ALWAYS AS (CAST(hauskey AS BIGINT)) STORED,
    k_strid BIGINT GENERATED ALWAYS AS (CAST(strid AS BIGINT)) STORED,
    k_fach_onrp BIGINT GENERATED ALWAYS AS (CAST(fach_onrp AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_hauskey),
    FOREIGN KEY (attempt_id,k_strid) REFERENCES r04(attempt_id,k_strid) DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX buildings_by_street ON r06(attempt_id,k_strid,k_hauskey);

CREATE TABLE r07 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    hauskey_alt TEXT NOT NULL CHECK (length(hauskey_alt) BETWEEN 1 AND 13)
        CHECK (ltrim(hauskey_alt,'0123456789')=''),
    hauskey TEXT NOT NULL CHECK (length(hauskey) BETWEEN 1 AND 13)
        CHECK (ltrim(hauskey,'0123456789')=''),
    geb_bez_alt TEXT NOT NULL CHECK (length(geb_bez_alt) BETWEEN 1 AND 25),
    gebtyp TEXT NOT NULL CHECK (length(gebtyp) BETWEEN 1 AND 4 AND CAST(gebtyp AS BIGINT) = 2)
        CHECK (ltrim(gebtyp,'0123456789')=''),
    k_hauskey_alt BIGINT GENERATED ALWAYS AS (CAST(hauskey_alt AS BIGINT)) STORED,
    k_hauskey BIGINT GENERATED ALWAYS AS (CAST(hauskey AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_hauskey_alt),
    FOREIGN KEY (attempt_id,k_hauskey) REFERENCES r06(attempt_id,k_hauskey) DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX aliases_by_building ON r07(attempt_id,k_hauskey);

CREATE TABLE r08 (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    record_no BIGINT NOT NULL CHECK (record_no > 1),
    hauskey TEXT NOT NULL CHECK (length(hauskey) BETWEEN 1 AND 13)
        CHECK (ltrim(hauskey,'0123456789')=''),
    aplz TEXT NOT NULL CHECK (length(aplz) BETWEEN 1 AND 6)
        CHECK (ltrim(aplz,'0123456789')=''),
    bbz_plz TEXT NOT NULL CHECK (length(bbz_plz) BETWEEN 1 AND 6)
        CHECK (ltrim(bbz_plz,'0123456789')=''),
    botenbez TEXT NOT NULL CHECK (length(botenbez) BETWEEN 1 AND 6)
        CHECK (ltrim(botenbez,'0123456789')=''),
    etappen_nr TEXT NOT NULL CHECK (length(etappen_nr) BETWEEN 1 AND 3)
        CHECK (ltrim(etappen_nr,'0123456789')=''),
    lauf_nr TEXT NOT NULL CHECK (length(lauf_nr) BETWEEN 1 AND 6)
        CHECK (ltrim(lauf_nr,'0123456789')=''),
    ndepot TEXT CHECK (length(ndepot) BETWEEN 1 AND 60),
    k_hauskey BIGINT GENERATED ALWAYS AS (CAST(hauskey AS BIGINT)) STORED,
    PRIMARY KEY (attempt_id,record_no),
    UNIQUE (attempt_id,k_hauskey),
    FOREIGN KEY (attempt_id,k_hauskey) REFERENCES r06(attempt_id,k_hauskey) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE source_audit (
    attempt_id BIGINT NOT NULL REFERENCES editions(attempt_id) ON DELETE CASCADE,
    rule TEXT NOT NULL,
    occurrences BIGINT NOT NULL CHECK (occurrences >= 0),
    PRIMARY KEY (attempt_id,rule)
);
