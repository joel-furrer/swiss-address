# Database Integrity Review

## 1. Review-Metadaten und Arbeitsauftrag

- Repository: [joel-furrer/swiss-address](https://github.com/joel-furrer/swiss-address)
- Branch: `refactor/idiomatic-nixos`
- Untersuchter Pfad: [db/migrations](https://github.com/joel-furrer/swiss-address/tree/refactor/idiomatic-nixos/db/migrations)
- Baseline: Migrationen 001–007; letzter im untersuchten Migrationsverzeichnis angezeigter Commit: `f8de04fa222c26a79ae35a2f48f04e89e9b155da`.
- Datenbank: IBM Db2 LUW; laut [db/README.md](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/README.md) qualifizierte Referenzversion 12.1.5.0.
- Review-Datum: 2026-12-18.
- Status: statisches externes Review; Findings noch nicht im Zielsystem reproduziert oder implementiert.
- Scope: Datenintegrität, Transaktionen, Lifecycle, Concurrency, Provenienz, Schema-Kompatibilität, Security, Reproduzierbarkeit, Tests, Performance und Wartbarkeit.

### 1.1 Auftrag an Codex

Dieses Dokument ist ein **Review und Arbeits-Backlog, keine bereits freigegebene Implementierungsspezifikation**. Die Findings müssen anhand des aktuellen Checkouts, der Anforderungen, des offiziellen Quellformats, der Rust-Aufrufer, Deployment-Skripte und vorhandenen Tests überprüft werden. Aktuelle Repository-Konventionen und AGENTS.md sind verbindlich.

1. Lies dieses Dokument vollständig. Ermittle den aktuellen Commit und alle relevanten Repository-Anweisungen.
2. Untersuche den Ist-Zustand und referenziere für jedes Finding konkrete Dateien, Zeilen, Routinen, Tests und Anforderungen. Prüfe insbesondere die Transaktionsgrenzen, den Migrationsrunner, Reader/Writer, Receipts, Lifecycle/Recovery, Rechte und bestehende Nix-Quality-Gates.
3. Klassifiziere jedes Finding als `confirmed`, `partially-confirmed`, `already-mitigated`, `not-applicable`, `requires-decision` oder `unverified`. Gib Belege und Begründung an. Prioritäten sind vorläufig; aktualisiere sie anhand der tatsächlichen Auswirkungen. Eine behauptete Absicherung ohne Beleg genügt nicht.
4. Unterscheide konkrete Defekte, offene Produktentscheidungen, Defense-in-depth und optionale Architekturverbesserungen. Implementiere keine neue Abstraktion nur deshalb, weil sie hier vorgeschlagen wird.
5. Lege zunächst einen priorisierten, kleinen, kohärenten Implementierungsplan mit Abhängigkeiten, Regressionstests, Migrations- und Deployment-Strategie sowie offenen Entscheidungen vor. Hole eine explizite Freigabe für Entscheidungen mit Auswirkungen auf öffentliche Verträge, historische Daten, Berechtigungen, Architektur und Deployment ein.
6. Implementiere nach Freigabe jedes bestätigte Finding testgetrieben, in kleinen nachvollziehbaren Änderungen. Bevorzuge vorhandene Mechanismen. Bewahre alle bestehenden fachlichen Invarianten.
7. Verändere bereits angewendete Migrationen nicht. Nutze Forward Migrations und prüfe deren Checksums. Keine stillen Backfills erfundener Metadaten, keine destruktiven Korrekturen historischer Daten, keine abgeschwächten Tests oder Quality Gates.
8. Verwende die deklarierte, gepinnte Nix-Umgebung und die etablierten Projektbefehle. Keine globalen Tool-Installationen oder unaufgeforderten Änderungen an Lockfiles, CI, Abhängigkeiten oder Sicherheitsregeln. Source Code, Comments und Log-Ausgaben in Englisch; Einrückung entsprechend Projektkonventionen (bei manuellen Einrückungen vier Stellen).
9. Führe die einschlägigen statischen Checks und realen Db2-Tests auf einer dedizierten Testdatenbank aus. Keine Tests gegen Produktion. Verifiziere insbesondere Failure- und Concurrency-Pfade mit unabhängigen Verbindungen. Dokumentiere Befehle, Engine-Version, Ergebnisse und nicht ausführbare Checks.
10. Liefere pro Finding einen Abschlussnachweis (Status, Evidence, Fix, Tests, verbleibendes Risiko). Nicht ausgeführte Tests dürfen nicht als bestanden gelten. Commit, Push, Deployment oder produktive Migration nur nach ausdrücklicher Freigabe.

Empfohlenes Fortschrittsformat:

| ID | Status | Evidenz im aktuellen Checkout | Entscheidung / Fix | Tests und Resultat |
| --- | --- | --- | --- | --- |
| DB-01 | unverified | Noch zu ermitteln | Noch offen | Nicht ausgeführt |

### 1.2 Quellen und Grenzen

- [001_directory.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/001_directory.sql)
- [002_publication.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/002_publication.sql)
- [003_source_validation.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/003_source_validation.sql)
- [004_input_provenance.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/004_input_provenance.sql)
- [005_edition_lifecycle.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/005_edition_lifecycle.sql)
- [006_routing_observations.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/006_routing_observations.sql)
- [007_reader_manifest.sql](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/migrations/007_reader_manifest.sql)
- [db/README.md](https://github.com/joel-furrer/swiss-address/blob/refactor/idiomatic-nixos/db/README.md)
- [IBM Db2 12.1 SQL PL Reference (PDF)](https://public.dhe.ibm.com/ps/products/db2/info/vr121/pdf/en_US/db2_sql_apps_121.pdf)

Die sieben SQL-Dateien und die Datenbank-Dokumentation wurden gelesen. Die Rust-Aufrufer, das gesamte Provisioning, die bereits vorhandenen Tests und die laufende Db2-Instanz wurden nicht vollständig überprüft. Branch-Links sind veränderlich; bei der tatsächlichen Bearbeitung den Commit festhalten. Alle SQL-Fragmente sind illustrative Fix-Vorschläge und **keine auf Db2 verifizierten Migrationspatches**. Vorgeschlagene SQLSTATEs, API-Parameter, Names und Migrationsnummern sind vor Übernahme auf Kollisionen und Konventionen zu prüfen.

### 1.3 Prioritäten

- **P0 — MUST FIX:** Mögliche Verletzung einer zentralen Integritäts-/Atomaritätsinvariante. Sofort verifizieren; bei Bestätigung vor weiteren betroffenen Releases beheben.
- **P1 — MUST FIX:** Notwendige Robustheit, Nachvollziehbarkeit, Kompatibilität oder Betriebssicherheit; tatsächliche Implementierung abhängig vom Produktvertrag und vorhandenen Absicherungen.
- **P2 — SHOULD FIX:** Wartbarkeit/Performance oder zusätzliche Absicherung; Nutzen gegen Komplexität abwägen.

Die P0-Einstufung bei DB-04 und DB-05 ist ausdrücklich an den beabsichtigten Produktions- bzw. Quelltreuevertrag gebunden. Ein statischer SQL-Befund ist nicht gleichbedeutend mit einem reproduzierten Produktionsdefekt.

## 2. Executive Summary

Das bestehende Modell ist ein **Immutable Versioned Dataset mit Staging, Validated Publication und Atomic Pointer Switching**. Die Kernarchitektur ist sinnvoll und sollte erhalten bleiben. Die grössten Risiken liegen in der Control Plane und den Grenzen zwischen Datenbank, Importer, Reader und Deployment: atomare Procedures, Publication Generation, konkurrierende Lease- und Lifecycle-Operationen, vollständige Importverträge, Schema-Kompatibilität, historische Semantik und Reconciliation.

| ID | Priorität | Finding |
| --- | --- | --- |
| DB-01 | P0 | Unzureichend abgesicherte Procedure-Atomarität |
| DB-02 | P0 | ABA-Problem beim Publication Pointer |
| DB-03 | P0 | Race Condition zwischen Bulk Lease und Editionsverwaltung |
| DB-04 | P0 (bedingt) | Produktionspublikation ohne verpflichtende Provenienz und Build-Metadaten |
| DB-05 | P0 (bedingt) | Importierte Datensätze nicht vollständig an Quellmanifest gebunden |
| DB-06 | P1 | Inkonsistente Semantik ausgemusterter Editionen |
| DB-07 | P1 | Nicht ausreichend validiertes Gültigkeitsdatum |
| DB-08 | P1 | Uneindeutige Chronologie nach Reaktivierung |
| DB-09 | P1 | Unvollständige Manifest-Prüfung bei Wiederholungsimporten |
| DB-10 | P1 | Unvollständige Fehlersemantik von fail_import |
| DB-11 | P1 | Crash Recovery und persistente Bulk Leases |
| DB-12 | P1 | Singleton- und Pointer-Invarianten |
| DB-13 | P1 | Unvollständige Schema-Kompatibilitätsprüfung |
| DB-14 | P1 | Schema Drift trotz korrekter Checksums |
| DB-15 | P1 | Reader-Transaktionen und TOCTOU-Problematik |
| DB-16 | P1 | Unvollständige lexikalische Quelldatenvalidierung |
| DB-17 | P1 | Fehlender expliziter Sentinel-Vertrag |
| DB-18 | P1 | Historische Validierung ohne Regelversionierung |
| DB-19 | P1 | Unvollständiger Lifecycle Audit Trail |
| DB-20 | P1 | Potenziell nicht deterministische Fehlerdiagnosen |
| DB-21 | P1 | Effektive Rechte und zentrale Invarianten |
| DB-22 | P2 | Tabellenweite Locks und Lock-Reihenfolge |
| DB-23 | P2 | Mehrfachscans und Performance-Budgets |
| DB-24 | P2 | Redundante Procedure-Definitionen |
| DB-25 | P2 | Instabile View-Verträge durch SELECT * |
| DB-26 | P1 | Verbindliche Kompatibilitäts- und Upgrade-Testmatrix |
| DB-27 | P1 | Migrationen und aktive Betriebsoperationen koordinieren |
| DB-28 | P1 | Retention fehlgeschlagener Attempts |
| DB-29 | P1 | Wiederaufnehmbare Garbage Collection |
| DB-30 | P2 | Attempt- und Editionsidentität unterscheiden |
| DB-31 | P1 | Zeitsemantik dokumentieren |
| DB-32 | P1 | Quell- und Speicherlängen unterscheiden |
| DB-33 | P2 | Input Source und mehrfache Akquisition unterscheiden |
| DB-34 | P1 | SQL-Migrationsformat robust validieren |

## 3. Bestand und Architektur

| Migration | Aufgaben und zentrale Objekte |
| --- | --- |
| 001_directory.sql | attempt, publication, audit, r00–r08; zusammengesetzte editionsbezogene Schlüssel; Generated Columns; Indizes; offene Staging-Trigger; editions, h00–h08, v00–v08 |
| 002_publication.sql | begin_import, fail_import, publish; Share Locks; Manifest, Beziehungen, Audit, erwarteter Vorgänger; Reader-/Writer-Grants |
| 003_source_validation.sql | publication_checks-Trigger: globale, lückenlose Record-Positionen und Klassifikationswerte |
| 004_input_provenance.sql | input_source, register_input; lokale Akquisitionsdaten mit Hash-Bindung |
| 005_edition_lifecycle.sql | retired_at, importer_version, import_schema; bulk_lease, edition_change, release_bulk_writer, record_selection, check_chronology; record_import_build, manage_edition; begin_import und editions ersetzt |
| 006_routing_observations.sql | route_postcode_difference; ROUTE_APLZ_DIFFERENT; publish ersetzt: gültige abweichende Routing-PLZ akzeptieren; Schema-Kompatibilitätsversion 6 |
| 007_reader_manifest.sql | reader_manifest als Projektion von schema_migration; Schema-Kompatibilitätsversion 7 |

Das Migration Ledger `schema_migration` wird ausserhalb der sieben Skripte bereitgestellt. Schema-Versionierung und Dateneditionierung sind getrennte Konzepte.

```mermaid
erDiagram
    attempt ||--o{ audit : observes
    attempt ||--o| input_source : provenance
    attempt ||--o| bulk_lease : owns
    attempt o|--o| publication : selected
    attempt o|--o{ edition_change : previous
    attempt ||--o{ edition_change : selected
    attempt o|--o{ attempt : predecessor
    attempt ||--o| r00 : header
    attempt ||--o{ r01 : locality
    attempt ||--o{ r02 : locality_alias
    attempt ||--o{ r03 : municipality
    attempt ||--o{ r04 : street
    attempt ||--o{ r05 : street_alias
    attempt ||--o{ r06 : building
    attempt ||--o{ r07 : building_alias
    attempt ||--o{ r08 : route
    r03 ||..o{ r01 : K_BFSNR
    r01 ||..o{ r02 : K_ONRP
    r01 ||..o{ r04 : K_ONRP
    r04 ||..o{ r05 : K_STRID
    r04 ||..o{ r06 : K_STRID
    r06 ||..o{ r07 : K_HAUSKEY
    r06 ||..o| r08 : K_HAUSKEY
```

Alle fachlichen Beziehungen gelten innerhalb derselben attempt_id. Gestrichelte Beziehungen im Diagramm sind fachliche, bei Publikation validierte Beziehungen, keine deklarativen Foreign Keys zwischen den Record-Tabellen. Die tatsächliche Semantik ergibt sich aus den Publikationsregeln und dem Postformat.

Beibehalten: edition-scoped Primary Keys, originalgetreue Quellfelder, numerische Generated Columns, Staging, differenzierte Validierung, historische Editionen, kontrollierter Pointer-Wechsel, SHA-256-Identität, Forward-only Migrations und Least Privilege.

## 4. Kritische Datenintegrität und Transaktionen

### DB-01 — Procedure-Atomarität (P0, MUST FIX)

**Betroffen:** 002, 004–007; insbesondere publish und record_import_build.

**Befund:** Die SQL-Procedures verwenden gewöhnliche BEGIN/END-Blöcke. Bei Db2 SQL PL sind diese standardmässig NOT ATOMIC. Bei einer nicht abgefangenen Exception werden bereits erfolgreiche Teiloperationen nicht grundsätzlich automatisch zurückgerollt; der Caller muss die Unit of Work korrekt beenden. Siehe IBM Db2 12.1 SQL PL Reference (Abschnitt Structure of SQL procedures). Trigger mit BEGIN ATOMIC schützen nicht automatisch die gesamte aufrufende Procedure.

**Fehlerszenario:** publish erstellt mehrere Audit-Einträge, danach scheitert die Vorgängerprüfung (75016), chronology/source-validation oder Pointer-Änderung. Ein falscher Caller-Commit könnte Teiländerungen persistieren. Ein Retry kann mit (attempt_id, rule) kollidieren. record_import_build kann vor späterer Validierung eine Lease anlegen. Prüfe explizit, ob sämtliche tatsächlichen Caller bei jedem Fehler rollbacken und wie Autocommit sowie unklare Commit-Ergebnisse behandelt werden. Kein beobachteter Produktionsschaden behauptet.

**Fix:** Atomare fachliche Operationen bevorzugen, z. B. falls auf Ziel-Db2 mit allen benötigten Statements zulässig:

```sql
CREATE OR REPLACE PROCEDURE chaddr.publish (
    IN p_id BIGINT
)
LANGUAGE SQL
MODIFIES SQL DATA
BEGIN ATOMIC
    -- Acquire locks.
    -- Validate all publication invariants.
    -- Record audit results.
    -- Transition the attempt and update the pointer.
END@
```

Ist dies mit dem notwendigen Locking/SQL PL nicht möglich, explizites Savepoint-/Fehlerbehandlungskonzept mit ROLLBACK TO SAVEPOINT und RESIGNAL, nach Prüfung der Db2-Semantik. Caller kontrolliert die Unit of Work; keine versteckten COMMITs. In record_import_build Validierung vor Mutation; alle zusammengehörigen Mutationen atomar. Error Paths dürfen nicht als Erfolg quittiert werden.

**Akzeptanztests:**
- [ ] Fehler nach erstem/letztem Audit-INSERT hinterlässt keine fachliche Teilmenge.
- [ ] Source-Validation- und Chronology-Fehler persistieren weder neuen Status noch Pointer noch neue Audit-Teilergebnisse.
- [ ] Fehler am Pointer-Update verhindert sämtliche Pub-Teiländerungen.
- [ ] Fehler nach Lease Acquisition hinterlässt keine neue Lease.
- [ ] Absichtlich fehlerhafter Caller, der nach Procedure-Fehler committet, kann keine inkonsistente fachliche Teiloperation persistieren (oder ein nachweisbar gleichwertiger, erzwungener Transaktionsvertrag).
- [ ] Verlust der Commit-Antwort führt zur Reconciliation statt blindem Retry.

### DB-02 — ABA-Problem beim Publication Pointer (P0, MUST FIX)

**Betroffen:** 002, 005–007; publish, begin_import, manage_edition.

**Befund:** publish prüft current_edition IS DISTINCT FROM expected_previous. Seit ACTIVATE kann Pointer A → B → A wechseln. Ein bei A gestarteter Import sieht am Ende wieder A, erkennt die zwischenzeitlichen Änderungen nicht. Gleiches Prinzip bei manage_edition mit expected active digest. Wenn der Vertrag lautet, jede zwischenzeitliche Änderung zu erkennen, genügt Zustandsvergleich nicht.

```mermaid
sequenceDiagram
    participant I as Importer
    participant P as Publication
    participant M as Manager
    I->>P: Start at A, generation 10
    M->>P: Activate B, generation 11
    M->>P: Activate A, generation 12
    I->>P: Publish with expected A / 10
    P-->>I: Reject stale generation
```

**Fix:** Monoton steigende Generation im Publication-Singleton, beim Importbeginn unter demselben Lock erfassen; bei publish/manage mit aktueller Generation vergleichen, mindestens zusätzlich zur bestehenden ID/Digest-Prüfung.

```sql
ALTER TABLE chaddr.publication
    ADD COLUMN generation BIGINT NOT NULL DEFAULT 0@

ALTER TABLE chaddr.attempt
    ADD COLUMN expected_generation BIGINT@

-- Under the shared control protocol, only on a real pointer change:
UPDATE chaddr.publication
SET
    edition_id = p_target_id,
    generation = generation + 1
WHERE slot = 1;
```

```sql
IF current_generation IS DISTINCT FROM expected_generation THEN
    SIGNAL SQLSTATE '75028'
        SET MESSAGE_TEXT = 'Publication generation changed';
END IF;
```

No-op-Aktivierungen ändern die Generation nicht; Rollbacks persistieren keine Generationserhöhung. Ein bestehender letzter change_id wäre eine Alternative, sofern dessen Vertrag gleichwertig ist. Offene Legacy-STAGING-Attempts vor Upgrade abschliessen/reconciliieren; ursprüngliche Generation nicht erfinden.

**Akzeptanztests:**
- [ ] A → B und A → B → A werden erkannt.
- [ ] Veraltete administrative Generation wird abgelehnt.
- [ ] Unveränderte Generation funktioniert.
- [ ] No-op erhöht Generation nicht.
- [ ] Transaction rollback lässt persistierte Generation unverändert.
- [ ] Offene Legacy-Attempts sind sicher behandelt.

### DB-03 — Race Condition zwischen Bulk Lease und Editionsverwaltung (P0, MUST FIX)

**Betroffen:** 005–007, record_import_build und manage_edition.

**Befund:** manage_edition sperrt publication exklusiv und prüft EXISTS(bulk_lease). record_import_build versucht die Lease zu übernehmen, ohne offensichtlich denselben Serialisierungspunkt zu erwerben. Unter geeigneter Isolation/Lock-Semantik ist eine Check-then-act-Race möglich: Manager sieht keine Lease, Writer erwirbt Lease, Manager aktiviert/retired trotzdem. Ob dies tatsächlich möglich ist, muss mit zwei Sessions auf der Zielversion reproduziert werden. Keine Race pauschal als bewiesen behandeln.

**Fix:** Ein gemeinsames, für alle Lifecycle-Operationen verbindliches Locking-Protokoll (z. B. Control Lock auf Singleton). Lease Acquisition, Publikation, Failure, Management, Recovery und GC müssen Zustandsprüfung und Mutation unter diesem Protokoll durchführen. Keine Sperre während des gesamten Bulk-Ladevorgangs halten. Lockreihenfolge inkl. Table Locks, Attempt und Lease explizit definieren; mögliche Deadlocks analysieren; DB-22 beachten. Für erforderliche gegenseitige Ausschlüsse nicht auf zufällige Predicate Locks verlassen.

**Akzeptanztests:**
- [ ] Deterministische Zwei-Session-Tests für beide Reihenfolgen.
- [ ] Kein Editionswechsel innerhalb einer gültigen Bulk Lease, soweit der Produktvertrag dies untersagt.
- [ ] Lease Acquisition und Management werden serialisiert.
- [ ] Keine inkonsistente Folge bei Commit/Rollback.
- [ ] Keine neuen vermeidbaren Deadlocks.

### DB-04 — Publikation ohne Provenienz und Build-Metadaten (P0, bedingt)

**Betroffen:** 004–007.

**Befund:** publish verlangt input_source, importer_version, import_schema und eigene bulk_lease nicht zwingend. Ein Writer kann begin_import aufrufen, gültige Zeilen laden und ohne register_input/record_import_build publizieren. Die Dokumentation nennt bewusst vereinfachte synthetische SQL-Fixtures. Ist vollständige Provenienz und kompatibler Importer eine Produktionsinvariante, ist dies ein Bypass. Prüfe REQUIREMENTS und tatsächliche CLI-Implementierung; entscheide, ob die Datenbankgrenze selbst zwingend ist.

**Fix:** Für neue Produktionspublikationen unter korrekten Locks prüfen:

```sql
IF NOT EXISTS (
    SELECT 1
    FROM chaddr.input_source
    WHERE attempt_id = p_id
) THEN
    SIGNAL SQLSTATE '75029'
        SET MESSAGE_TEXT = 'Input provenance is required';
END IF;
```

```sql
IF NOT EXISTS (
    SELECT 1
    FROM chaddr.attempt
    WHERE attempt_id = p_id
        AND importer_version IS NOT NULL
        AND import_schema = expected_schema_version
) THEN
    SIGNAL SQLSTATE '75030'
        SET MESSAGE_TEXT = 'Compatible importer build metadata is required';
END IF;
```

```sql
IF NOT EXISTS (
    SELECT 1
    FROM chaddr.bulk_lease
    WHERE attempt_id = p_id
) THEN
    SIGNAL SQLSTATE '75031'
        SET MESSAGE_TEXT = 'Attempt does not own the bulk lease';
END IF;
```

`expected_schema_version` steht hier für die zentrale, exakt verifizierte Compatibility Policy. Gültige Test-Provenienz und Build-Metadaten für Fixtures bevorzugen. Falls vereinfachter Testweg unverzichtbar ist, isolierte Testdatenbank/Test-Harness; Produktionsvertrag nicht still aufweichen. Legacy-Editionen lesbar halten, fehlende Provenienz nicht erfinden.

**Akzeptanztests:**
- [ ] Fehlende Provenienz, Build-Version, Schema-Version oder eigene Lease verhindern Produktionspublikation.
- [ ] Falsche oder veraltete Schema-Version scheitert.
- [ ] Gültiger Produktionsimport und synthetische Tests funktionieren.
- [ ] Historische vor der Einführung publizierte Editionen bleiben lesbar.

### DB-05 — Quellmanifest nicht vollständig an importierte Daten gebunden (P0, bedingt)

**Betroffen:** 001–004, 006, Rust-Importer/Receipts.

**Befund:** archive_sha256/member_sha256, Header, Record Count, Positionen und Beziehungen beweisen noch nicht, dass gespeicherte fachliche Felder genau aus dem verifizierten Member stammen. Ein Parserfehler kann etwa Hauptstrasse durch Bahnhofstrasse ersetzen, ohne Beziehungen/Keys zu verletzen. Nur kritisch in diesem Umfang, wenn vollständige Quelltreue überprüfbar garantiert werden soll. Prüfe zuerst existierende Receipt- und Reconciliation-Mechanismen; keine parallele redundante Infrastruktur bauen.

**Fix:** Unabhängige Reconciliation zwischen verifizierter Quelldatei und persistiertem relationalem Inhalt. Deterministische Counts und kanonische SHA-256-Digests pro Record-Typ, erwartete Werte unabhängig von der zu verifizierenden Importlogik ableiten. Datenbankinhalt sortiert nach record_no lesen und vergleichen, bevor aus validiertem Staging publiziert wird. Konsistenter Freeze/Transaktionsvertrag notwendig; nach der Prüfung dürfen keine Daten verändert werden.

```sql
CREATE TABLE chaddr.record_manifest (
    attempt_id BIGINT NOT NULL
        REFERENCES chaddr.attempt,
    record_type SMALLINT NOT NULL,
    expected_count BIGINT NOT NULL,
    canonical_sha256 CHAR(64) NOT NULL,
    canonicalization_version INTEGER NOT NULL,
    PRIMARY KEY (attempt_id, record_type),
    CHECK (record_type BETWEEN 0 AND 8),
    CHECK (expected_count >= 0)
)@
```

Canonicalization: feste Feldreihenfolge und Record-Position, UTF-8, explizite NULL-Darstellung, kollisionsfreie Feldgrenzen (z. B. Längenpräfixe), keine locale-abhängige Konvertierung, Erhalt führender Nullen, Versionierung des Formats. Erwarteten Hash nicht aus denselben fehlerhaft geparsten Werten erzeugen. Quelle/Hash-Konsistenz ist keine Authentifizierung des Herausgebers; dafür separat vertrauenswürdige Signatur oder Referenz-Hash erforderlich. Performance messen; schlankste gleichwertige Absicherung wählen.

**Akzeptanztests:**
- [ ] Geändertes einzelnes Fachfeld, vertauschte Werte, fehlende oder doppelte Records erkannt.
- [ ] NULL-Semantik, Unicode, führende Nullen und Feldgrenzen korrekt.
- [ ] Identische Eingaben ergeben identische Digests.
- [ ] Manipulierter Datenbestand scheitert trotz korrekter ursprünglicher Manifestangaben.
- [ ] Quelle unabhängig überprüft, keine Änderung zwischen Reconciliation und Publish.

## 5. Editionsverwaltung und Lifecycle

### DB-06 — Retired Editions und historische Views (P1, MUST FIX)

**Betroffen:** 001, 005.

**Befund:** editions filtert PUBLISHED AND retired_at IS NULL; h00–h08 filtern weiterhin nur PUBLISHED. RETIRE setzt lediglich retired_at; physische Zeilen bleiben bis GC erhalten. Eine Edition kann aus der Übersicht verschwinden und trotzdem über hXX lesbar sein. Der Vertrag ist inkonsistent oder zumindest erklärungsbedürftig.

**Fix:** Produktentscheidung: Wenn Retirement regulären Reader-Zugriff beendet (Empfehlung), sämtliche hXX analog ändern, und vXX zusätzlich gegen ungültigen Pointer absichern. Falls direkter historischer Zugriff bis GC bewusst erlaubt ist, das explizit dokumentieren und testen. RETIRE (logische Ausmusterung) von GC (physischer Löschung) trennen.

```sql
CREATE OR REPLACE VIEW chaddr.h01 AS
SELECT r.*
FROM chaddr.r01 r
JOIN chaddr.attempt a
    ON a.attempt_id = r.attempt_id
WHERE a.state = 'PUBLISHED'
    AND a.retired_at IS NULL@
```

Für vXX zusätzlich Join auf publication, PUBLISHED und nicht retired. Final explizite Spaltenlisten (DB-25). Metadaten, Provenienz, Validierungsergebnisse und Schutz des unmittelbar zuvor ausgewählten Datenstands erhalten.

**Akzeptanztests:**
- [ ] Retired Edition fehlt in editions und gemäss Vertrag in hXX.
- [ ] Aktive/retained Editionen bleiben lesbar.
- [ ] Retired Edition kann nicht reaktiviert werden.
- [ ] Nach GC bleiben Audit/Metadaten erhalten.
- [ ] Unterbrochene GC ist sicher wiederaufnehmbar.

### DB-07 — Gültigkeitsdatum (P1, MUST FIX)

**Betroffen:** 001, 002, 005, r00.VDAT und gegebenenfalls r01.GILT_AB_DAT.

**Befund:** effective_date CHAR(8) und lexikalischer Vergleich sind nur bei garantiert gültigem YYYYMMDD korrekt. 20261301, 20260230, 20260229, ABCDEFGH oder 99999999 können bei identischem ungültigem Header die Gleichheitsprüfung passieren, sofern andere Schichten nicht validieren. Prüfe das offizielle Quellformat.

**Fix:** Originaldarstellung erhalten; typisierte DATE-Projektion (bevorzugt Generated Column, sofern kompatibler deterministischer Db2-Ausdruck zulässig, sonst kontrollierte Procedure/Trigger mit Konsistenzregel). Chronologie auf DATE. Eingabeprüfung auf kalendarische Gültigkeit, exakte Originalform und dokumentierte Sonderwerte. GILT_AB_DAT separat nach seiner tatsächlichen Spezifikation prüfen. Historische ungültige Werte nicht still korrigieren.

**Akzeptanztests:**
- [ ] Gültige Daten, Schaltjahre; ungültige Monate/Tage, nichtnumerische Werte.
- [ ] Originalwert bleibt erhalten.
- [ ] Sentinel-Sonderwerte werden nur gemäss Spezifikation behandelt.
- [ ] Upgrade diagnostiziert historische problematische Daten ohne Löschung.

### DB-08 — Chronologie nach Reaktivierung (P1, MUST FIX / Produktentscheidung)

**Betroffen:** check_chronology in 005.

**Befund:** Prüfung neuer Edition gegen bei Importbeginn aktive Edition, nicht gegen höchste jemals publizierte effective_date. Beispiel: Januar A publizieren; März C publizieren; Januar A reaktivieren; Februar B importieren. B ist neuer als A, aber älter als C. Aktive-relative Chronologie erlaubt B womöglich.

**Fix:** Produktvertrag festlegen: strict chronological publication (Empfehlung: neue Veröffentlichungen neuer als alle bisher publizierten Datenstände, auch retired) oder active-relative publication. Bewusste Rollbacks ausschliesslich per ACTIVATE. Prüfen, ob Herausgeber korrigierte Archive mit gleichem Datum liefert; falls ja, explizite Revision Policy statt stiller Lockerung.

```sql
IF EXISTS (
    SELECT 1
    FROM chaddr.attempt a
    WHERE a.state = 'PUBLISHED'
        AND a.effective_date_value >= n.effective_date_value
        AND a.attempt_id <> n.attempt_id
) THEN
    SIGNAL SQLSTATE '75020'
        SET MESSAGE_TEXT = 'Edition is not newer than the latest published edition';
END IF;
```

Die Prüfung muss unter demselben Serialisierungsprotokoll erfolgen wie der Zustandswechsel.

**Akzeptanztests:**
- [ ] Neuere Edition akzeptiert, ältere/konfligierende abgelehnt.
- [ ] Nach Rollback wird gewählte Chronologie eingehalten.
- [ ] Retired Editionen bleiben gegebenenfalls Teil chronologischer Historie.
- [ ] Explizite Reaktivierung funktioniert weiterhin.
- [ ] Korrigierte Ausgabe gleicher effective_date gemäss dokumentiertem Vertrag.

### DB-09 — Inkonsistentes Manifest bei Wiederholung (P1, MUST FIX)

**Betroffen:** begin_import in 002 und 005.

**Befund:** Bei gefundenem published_digest wird PUBLISHED zurückgegeben, ohne sämtliche übergebenen Member-/Header-Metadaten zu vergleichen. Derselbe Archiv-Hash mit abweichendem Member-Hash/-Namen, effective_date, edition_code oder count deutet auf nicht deterministische Manifest-Erstellung oder API-Fehler hin.

**Fix:** Vor Replay-Resultat vollständige Content Identity vergleichen; bei Abweichung expliziter Manifest-Konflikt:

```sql
IF attempt_id_out IS NOT NULL THEN
    IF NOT EXISTS (
        SELECT 1
        FROM chaddr.attempt
        WHERE attempt_id = attempt_id_out
            AND archive_sha256 = p_archive
            AND member_sha256 = p_member
            AND member_name = p_name
            AND effective_date = p_date
            AND edition_code = p_code
            AND expected_rows = p_rows
    ) THEN
        SIGNAL SQLSTATE '75032'
            SET MESSAGE_TEXT = 'Published archive manifest differs';
    END IF;

    SET disposition = 'PUBLISHED';
END IF;
```

Retired-Check beibehalten. Content Identity und Acquisition Identity unterscheiden: lokaler Archivname kann bei identischem Inhalt variieren; Member-Name ist Teil des Manifests.

**Akzeptanztests:**
- [ ] Replay identischer Inhalte liefert dieselbe ID, reaktiviert nicht automatisch.
- [ ] Jede abweichende Manifest-Komponente erzeugt Fehler.
- [ ] Retired Replay bleibt verboten.
- [ ] Abweichender lokaler Name wird gemäss Provenienzvertrag behandelt.

### DB-10 — fail_import ohne expliziten Ausgang (P1, MUST FIX)

**Betroffen:** 002.

**Befund:** UPDATE ... WHERE attempt_id=p_id AND state='STAGING' überprüft nicht explizit ROW_COUNT. Unbekannte ID, bereits PUBLISHED und bereits FAILED können als gleichartiger No-op erscheinen. Fehlergrund wird auf nonblank geprüft, aber Lifecycle-Ergebnis ist unklar.

**Fix:** GET DIAGNOSTICS affected_rows = ROW_COUNT; bei null betroffenen Zeilen Existenz/State unter konsistenter Sperre prüfen. Unknown/NULL ID und PUBLISHED als Lifecycle-Konflikt. Wiederholung FAILED mit identischem Grund idempotent; anderen Grund nicht überschreiben, ggf. Recovery Event. Ausgabeparameter oder stabiler Fehlervertrag bevorzugt.

```sql
DECLARE affected_rows INTEGER DEFAULT 0;

UPDATE chaddr.attempt
SET state = 'FAILED', diagnostic = p_reason
WHERE attempt_id = p_id AND state = 'STAGING';

GET DIAGNOSTICS affected_rows = ROW_COUNT;
```

**Akzeptanztests:**
- [ ] STAGING → FAILED.
- [ ] Unknown/NULL ID, PUBLISHED, FAILED mit gleichem/abweichendem Grund.
- [ ] Zwei konkurrierende Failure-Aufrufe.
- [ ] Ursprüngliche Diagnose bleibt erhalten, Lease wird korrekt freigegeben.

### DB-11 — Persistente Bulk Leases und Crash Recovery (P1, MUST FIX)

**Betroffen:** 005–007, Importer und Operations/Receipts.

**Befund:** bulk_lease kennt nur slot und attempt_id. Nach Prozessabsturz nach Lease-Commit bleibt sie bestehen, solange kein State Transition STAGING → geschlossen stattfindet. Lease ohne sichtbaren Owner/Zeitpunkt ist schwer diagnostizierbar. Die Dokumentation erwähnt Receipt-Reconciliation bereits; zuerst vorhandenen Prozess prüfen.

**Fix:** Expliziter Recovery-Vertrag; falls nötig acquired_at, owner_token, fencing_token, optional Heartbeat. Kein blosser automatischer Timeout-Takeover: alter nur pausierter Prozess kann wieder anlaufen. Fencing erfordert tatsächliche Durchsetzung bei sämtlichen betroffenen Schreiboperationen; ein zusätzliches Attribut allein schützt native INSERTs nicht. Kontrolliert alte Attempts schliessen und mit in-flight Schreibtransaktionen koordinieren, bevor Lease freigegeben wird. Recovery serialisieren (DB-03), idempotent gestalten, dokumentieren und protokollieren. Wenn Receipt-Reconciliation bereits gleichwertig ist, diese beibehalten/verbessern.

```mermaid
stateDiagram-v2
    [*] --> Free
    Free --> Held : Acquire
    Held --> Free : Publish or fail
    Held --> RecoveryRequired : Owner lost
    RecoveryRequired --> Free : Reconcile and close attempt
```

**Akzeptanztests:**
- [ ] Prozesskill nach Lease Acquisition, beim Bulk-Import, vor Publish Commit.
- [ ] Verbindungsverlust, Datenbankneustart, verlorene Antwort nach Commit.
- [ ] Verwaister Attempt kontrolliert recoverbar.
- [ ] Alter Prozess kann nach Recovery keine Zeilen mehr einfügen.
- [ ] Recovery wiederholbar, fremde Lease nicht versehentlich freigegeben.

### DB-12 — Publication Singleton und Pointer-Invariante (P1, MUST FIX)

**Betroffen:** 001, 005.

**Befund:** CHECK(slot=1) + PK erzwingen höchstens eine Zeile, nicht genau eine. FK edition_id erzwingt Existenz, nicht PUBLISHED/retained. Normaler Writer besitzt keinen DELETE; Risiko hauptsächlich privilegierte Fehloperation/Schema Drift.

**Fix:** Initialisierung mit genau einem Slot; optional Schutztrigger BEFORE DELETE, Guard bei Pointer-Update: NULL nur im erlaubten Initialzustand, sonst PUBLISHED AND retired_at IS NULL. Health-/Startup-Check auf genau einen Slot und gültigen Ziel-Attempt; Inkonsistenz explizit melden, kein scheinbar gesundes leeres Verzeichnis. Owner kann DDL umgehen; kein absoluter Schutz vor Owner.

```sql
CREATE TRIGGER chaddr.protect_publication_slot
    NO CASCADE BEFORE DELETE
    ON chaddr.publication
    FOR EACH ROW
BEGIN ATOMIC
    SIGNAL SQLSTATE '75033'
        SET MESSAGE_TEXT = 'Publication slot cannot be deleted';
END@
```

**Akzeptanztests:**
- [ ] Zweiter Slot verboten, Löschung durch gewöhnliches DML verhindert.
- [ ] Pointer auf STAGING, FAILED oder RETIRED wird abgelehnt.
- [ ] Initial NULL erlaubt, kontrollierter First Publish funktioniert.
- [ ] Health Check erkennt fehlenden/inkonsistenten Slot.

## 6. Schema-Versionierung und Deployment

### DB-13 — Unvollständige Schema-Kompatibilität (P1, MUST FIX)

**Betroffen:** 005–007, Writer, Reader, Management.

**Befund:** MAX(version) = erwartetes Schema beweist keine lückenlose Versionsfolge und keine korrekten Checksums. Bei leerem Ledger gibt MAX NULL zurück, und gewöhnliches <> ist UNKNOWN, nicht TRUE. Migration 007 ermöglicht vollständige Reader-Prüfung; tatsächliche Rust-Aufrufer und Kompatibilitätsprofile verifizieren.

**Fix:** Gemeinsame deterministische Manifest-Verifikation: exakte Versionsmenge und Anzahl, exakte SHA-256-Werte, keine Lücken/Duplikate/unbekannten Zusätze, explizit erlaubte historische Profile. Erwartete Manifest-Liste aus unveränderten Release-Dateien beim Build generieren; Reader, Writer und Admin nutzen dieselbe Definition. SQL-seitig NULL-sicher:

```sql
IF (
    SELECT MAX(version)
    FROM chaddr.schema_migration
) IS DISTINCT FROM p_schema THEN
    SIGNAL SQLSTATE '75021'
        SET MESSAGE_TEXT = 'Importer schema mismatch';
END IF;
```

Dieser Fix allein ersetzt nicht die vollständige Manifest-Prüfung. Keine selbstreferenzielle Prüfsumme einer Migration in derselben Datei fest kodieren.

**Akzeptanztests:**
- [ ] Fehlende mittlere Migration, falscher Hash, zusätzliche Version, leeres Ledger führen zu Fehler.
- [ ] Explizit unterstützte historische Profile funktionieren.
- [ ] Inkompatible Build-Version wird nicht toleriert.
- [ ] Reader, Writer und Admin teilen denselben Kompatibilitätsvertrag.

### DB-14 — Schema Drift trotz korrekt gespeicherter Checksums (P1, MUST FIX)

**Befund:** Das Ledger dokumentiert angewandte Dateien, nicht den tatsächlichen Katalogzustand. Manuelles DDL (Trigger entfernen, Index löschen, View/Procedure ersetzen, Grant ändern) kann Ledger unverändert lassen.

**Fix:** Explizite, normalisierte Catalog Verification (z. B. `swiss-address verify-schema`, vorhandenes Äquivalent bevorzugen). SYSCAT-Kataloge für Tabellen/Spalten/Typen/Nullability, Constraints, Indizes, Trigger/Status, View-/Routine-Verträge und Definitionen, relevante Authorities/Berechtigungen und invalide Objekte prüfen. Zeitstempel, intern generierte IDs oder instanzspezifische Namen nicht blind hashen. Referenz aus gepinnter Engine und unveränderten Migrationen ableiten. Kein Ersatz für korrekt geschützte Owner-Rechte.

**Akzeptanztests:**
- [ ] Gelöschter publication_checks-Trigger erkannt.
- [ ] Geänderte publish-Procedure, Constraint, View oder relevanter Index erkannt.
- [ ] Zusätzliche unerlaubte Grants erkannt.
- [ ] Irrelevante interne IDs verursachen keine False Positives.
- [ ] Zwei sauber migrierte Datenbanken ergeben dieselbe normalisierte relevante Beschreibung.

### DB-15 — Reader-Transaktionen, TOCTOU und Edition Pinning (P1, MUST FIX)

**Betroffen:** 007, Reader, Connection Pool, GC.

**Befund:** Manifest View ermöglicht Prüfung, verhindert allein jedoch keine Schemaänderung zwischen Check und Query. Mehrabfragen gegen dynamische vXX können bei Publish/ACTIVATE zwischendurch Editionen mischen. Dokumentation/Commit zu 007 erwähnt Prüfung in jeder Reader-Transaktion als bereits adressierten Aspekt; zuerst konkrete Implementierung verifizieren.

```mermaid
sequenceDiagram
    participant R as Reader
    participant D as Db2
    participant W as Writer
    R->>D: Read schema manifest and pin edition 100
    R->>D: Read locality for 100
    W->>D: Publish edition 101
    R->>D: Read street for 100
    D-->>R: Same edition 100
```

**Fix:** Pro fachlichem Request definierte Transaktion: Manifest verifizieren; konkrete attempt_id pinnen; alle Queries und Joins an diese ID binden; geeignete Db2-Isolation und Sperr-/Retention-Vertrag für Migration, Retirement und GC. Ein einfacher Transaktionsblock garantiert ohne passende Isolation nicht automatisch Snapshot-Semantik. Sicherstellen, dass laufende alte Reads nicht durch GC entfernt werden. Reconnect/Pool darf keine veraltete Kompatibilitätsentscheidung übernehmen.

```sql
SELECT ...
FROM chaddr.h04 s
JOIN chaddr.h06 h
    ON h.attempt_id = s.attempt_id
    AND h.k_strid = s.k_strid
WHERE s.attempt_id = ?
```

Dieser Query ist illustrativ; hXX-Retirement-Filter und bereits gepinnte Reads benötigen abgestimmte Isolation.

**Akzeptanztests:**
- [ ] Publish/ACTIVATE zwischen zwei Reader-Queries mischt keine Editionen.
- [ ] Retirement/GC während eines historischen Requests deterministisch.
- [ ] Migration während Reader-Transaktion ist kontrolliert.
- [ ] Reconnect und Connection Pool verifizieren erwartetes Manifest erneut.
- [ ] Single-query- und multi-query-Verträge explizit geprüft.

## 7. Fachliche Datenvalidierung

### DB-16 — Lexikalische Validierung der Quelldaten (P1, MUST FIX)

**Betroffen:** 001, 003, Parser und Source Dictionary.

**Befund:** VARCHAR-Felder werden z. B. via BIGINT(ONRP) in numerische Schlüssel konvertiert. Konvertierbarkeit ist nicht zwingend identisch mit der zulässigen lexikalischen Form des Postformats. Mögliche Varianten 000123, 123, +123, Leerzeichen, leere Strings oder andere numerische Darstellungen; tatsächliches Db2-Verhalten und Quelldefinition verifizieren. NOT NULL verhindert keinen leeren oder whitespace-only String. Nicht pauschal korrekt dokumentierte Sonderwerte verbieten.

**Fix:** Eine einzige maschinenlesbare Source Field Specification (existierendes Dictionary erweitern, nicht duplizieren). Je Record-Typ und Feld: required/optional, genaue Quelllänge und Einheit, lexikalischer Typ, Pattern, erlaubte Codes, NULL-/Sentinel-Vertrag, numerische Projektion und Beziehungen. Parser und DB-Gates aus derselben fachlichen Spezifikation ableiten und mit unabhängiger Test-Evidenz verifizieren. Beispiel (Pattern und Länge zunächst anhand Post-Spezifikation bestätigen):

```yaml
record_types:
    R01:
        fields:
            ONRP:
                required: true
                lexical_type: decimal_identifier
            POSTLEITZAHL:
                required: true
                lexical_type: decimal_string
                length: 4
            PLZ_TYP:
                required: true
                lexical_type: decimal_code
                allowed_numeric_values:
                    - 10
                    - 20
                    - 30
                    - 40
                    - 80
```

Möglicher Constraint: `CHECK (REGEXP_LIKE(POSTLEITZAHL, '^[0-9]{4}$'))`. Zulässigkeit des konkreten Ausdrucks in Db2-CHECK prüfen; andernfalls geeigneter Validierungstrigger/Procedure. Keine implizite Konvertierungssemantik als fachlichen Vertrag verwenden.

**Akzeptanztests:**
- [ ] Positive/negative Beispiele je Feld, minimale/maximale Längen, Grenzwerte.
- [ ] Führende Nullen und Unicode korrekt erhalten.
- [ ] Leerstring, Whitespace, NULL, Vorzeichen und nicht erlaubte Zeichen getrennt getestet.
- [ ] Parser und DB interpretieren Format konsistent.
- [ ] Ungültige Quellfelder nicht durch unbeabsichtigte Normalisierung akzeptiert.
- [ ] Historisch zulässige Sonderwerte bleiben zulässig.

### DB-17 — Fehlender Sentinel-Vertrag (P1, MUST FIX)

**Betroffen:** 002, 003, 006.

**Befund:** IS NOT NULL, <> 0 und kombinierte 0-Bedingungen unterscheiden SQL NULL, numerische Null und gültige Referenzen. SQL WHERE akzeptiert nur TRUE; NULL <> 0 ergibt UNKNOWN, weshalb eine Prüfung ggf. übersprungen wird. Das kann korrekt sein, muss aber absichtlich pro Feld definiert werden.

**Fix:** Sentinel Matrix aus offizieller Formatspezifikation erstellen. Folgende Tabelle zeigt Prüfbereiche, keine freigegebene Interpretation unbekannter Werte.

| Feld | NULL | Numerisch 0 | Nichtnull-Referenz |
| --- | --- | --- | --- |
| BRIEFZ_DURCH | Spezifikation prüfen | Explizit festlegen | Existierende Zustellstelle, passende PLZ |
| STR_FACH_ONRP | Spezifikation prüfen | Postfach-Sentinel laut Regel prüfen | Existierende ONRP |
| FACH_ONRP | Spezifikation prüfen | Postfach-Sentinel laut Regel prüfen | Existierende ONRP |
| AGGLONR | Explizit festlegen | Beobachtung | Auflösbarkeit auditieren |
| APLZ | NOT NULL | Sonderfall prüfen | Gültige Routing-PLZ |
| BBZ_PLZ | NOT NULL | Sonderfall prüfen | Gültige Bezirk-PLZ |

Routing-Wahrheitstabelle für alle relevanten Kombinationen:

| APLZ | BBZ_PLZ | Prüfbedarf |
| --- | --- | --- |
| 0 | 0 | Vollständiger Sentinel-Fall |
| 0 | Gültig | Gemischter Sentinel-Fall |
| Gültig | 0 | Teilweise bekannte Routingdaten |
| Gültig | Gültig | Reguläres Routing, auch gültige Abweichung von locality_postal6 |
| Ungültig | Gültig | Unbekannte APLZ |
| Gültig | Ungültig | Unbekannte BBZ_PLZ |
| Nichtnumerisch | Beliebig | Lexikalische Validierung/Fehlerkategorie |

006 toleriert gültige abweichende APLZ und zählt ROUTE_APLZ_DIFFERENT ausser bei beiden numerisch null. Nicht-nullwertige BBZ_PLZ muss auflösbar sein. Die tatsächliche Behandlung gemischter Sentinel-Fälle exakt prüfen, nicht ohne Evidenz ändern. Bezeichnung von 0 als Zahl ausdrücklich von SQL NULL unterscheiden.

**Akzeptanztests:**
- [ ] Jede Kombination der Sentinel Matrix und Routing-Wahrheitstabelle.
- [ ] NULL ist nicht gleich 0; lexikalische Darstellung von 0 korrekt.
- [ ] Tolerierte Fälle besitzen definierte Audit-Ergebnisse.
- [ ] Ungültige Referenzen/Formatwerte erzeugen definierte Fehler.

### DB-18 — Versionierung von Validation Evidence (P1, MUST FIX)

**Betroffen:** audit, 006.

**Befund:** audit enthält nur attempt_id, rule, occurrences. Regeln können sich ändern (006: APLZ-Differenzen werden Beobachtung; Backfill nur retained PUBLISHED). Nicht ausgeführte Regel, null Treffer und später berechnetes Ergebnis sind unterschiedliche Tatsachen.

**Fix:** Zunächst prüfen, ob vorhandene Receipts/Policy-Versionen bereits genügen. Falls nicht: getrennte validation_run und validation_result oder äquivalentes append-only Modell, mit ruleset_version, schema_version, executed_at, purpose und outcome. Mögliche Zwecke PRE_PUBLICATION, POST_MIGRATION, REVALIDATION. Bestehende Ergebnisse nicht überschreiben; unbekannte Legacy-Rule-Version explizit als legacy/unknown, nicht erfinden. Definition von failed validation evidence und erfolgreicher Publication Evidence trennen; keine unbeabsichtigten persistierten Ergebnisse einer fehlgeschlagenen Publish-Transaktion (DB-01).

```mermaid
erDiagram
    attempt ||--o{ validation_run : validated_by
    validation_run ||--o{ validation_result : contains
    validation_run {
        BIGINT validation_run_id PK
        BIGINT attempt_id FK
        INTEGER ruleset_version
        INTEGER schema_version
        TIMESTAMP executed_at
        VARCHAR purpose
        VARCHAR outcome
    }
    validation_result {
        BIGINT validation_run_id PK,FK
        VARCHAR rule PK
        VARCHAR severity
        BIGINT occurrences
    }
```

**Akzeptanztests:**
- [ ] Zwei Regelversionen können dieselbe Edition prüfen; ältere Ergebnisse bleiben.
- [ ] Post-Migration-Backfill als solcher erkennbar.
- [ ] Nicht ausgeführte Regel unterscheidbar von null Treffern.
- [ ] Retired Evidence erhalten; keine fabrizierte Historie.
- [ ] Fehlgeschlagene vs. erfolgreiche Validierung unterscheidbar, atomare Publication bleibt erhalten.

## 8. Audit, Fehlerbehandlung und Security

### DB-19 — Administrativer Audit Trail (P1, MUST FIX)

**Betroffen:** 005, edition_change, administrative CLI.

**Befund:** edition_change dokumentiert Pointer-Wechsel mit previous_id, selected_id, changed_at. Nicht unbedingt Grund, individuelle Identität, Event-Typ, erwartete Generation, Build oder RETIRE/RECOVERY/GC (Pointer unverändert). Seed bei Migration 005 rekonstruiert nicht die gesamte alte Historie. SESSION_USER ist technische Db2-Identität, kein zuverlässiger Beleg eines einzelnen menschlichen Operators bei Shared Account.

**Fix:** edition_change als technische Pointer-Historie behalten. Vorhandenen OS/CLI Audit prüfen; nötigenfalls append-only Lifecycle Events mit kontrollierter Event-Typ-Enumeration. Individuelle Actor-Identität nur aus vertrauenswürdiger Authentisierung/Operations-Audit, nicht aus beliebigem String ableiten. Bei manuellen ACTIVATE/RETIRE Grund verlangen. Events erfolgreicher Operationen atomar mit State Transition speichern; fehlgeschlagene Versuche separat nachvollziehbar, keine Secrets.

```sql
CREATE TABLE chaddr.lifecycle_event (
    event_id BIGINT NOT NULL
        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_type VARCHAR(32) NOT NULL,
    attempt_id BIGINT REFERENCES chaddr.attempt,
    publication_generation BIGINT,
    actor VARCHAR(128) NOT NULL,
    reason VARCHAR(1024),
    event_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP
)@
```

Mögliche Events: IMPORT_STARTED, IMPORT_FAILED, EDITION_PUBLISHED, EDITION_ACTIVATED, EDITION_RETIRED, LEASE_ACQUIRED, LEASE_RELEASED, RECOVERY_EXECUTED, GARBAGE_COLLECTED. Ergänze erlaubte Werte und tatsächliche Actor-/Version-Provenienz, falls erforderlich.

**Akzeptanztests:**
- [ ] Publikation, Reaktivierung, Retirement, Recovery und GC erzeugen passendes Event.
- [ ] Rollback erzeugt kein erfolgreiches Event.
- [ ] Historische Events können normale Writer nicht ändern/löschen.
- [ ] Authentisierte Identität und Grund nachvollziehbar.
- [ ] Keine Credentials/Secrets in Logs und Diagnosen.

### DB-20 — Stabile, typisierte Fehlersemantik (P1, MUST FIX)

**Befund:** SQLSTATE 75015 fasst mehrere Relationship Violations zusammen. Client darf keine englischen MESSAGE_TEXTs parsen. Implizite Db2-Exceptions (Konvertierung, Unique Violation 23505, Deadlock/Rollback 40001) können auftreten, bevor fachlicher SIGNAL ausgeführt wird. Mehrere Trigger auf attempt.state können bei mehreren Fehlern unterschiedliche erste Diagnosen ergeben; keine unbelegte Garantie der Ausführungsreihenfolge.

| SQLSTATE | Bisherige fachliche Bedeutung |
| --- | --- |
| 75003 | Attempt closed to input |
| 75010 | Invalid attempt manifest |
| 75011 | Failure reason required |
| 75012 | Attempt missing/already closed |
| 75013 | Header mismatch |
| 75014 | Incomplete staging record count |
| 75015 | Relationship/postcode validation violation |
| 75016 | Stale predecessor / expected active digest |
| 75017 | Repeated, missing or out-of-range source position |
| 75018 | Unsupported source classification or sequence |
| 75019 | Input provenance mismatch |
| 75020 | Older or conflicting effective date |
| 75021 | Schema/importer/build/identity compatibility |
| 75022 | Target not a retained validated edition |
| 75023 | Active and previous editions protected |
| 75024 | Unknown management operation |
| 75025 | Matching archive retired |
| 75026 | Bulk import/lease conflict |
| 75027 | Unknown route addressing postcode |

**Fix:** Ein zentraler versionierter Katalog mit stabilen Kategorien, Retry-Policy und Originaldiagnose (SQLSTATE, SQLCODE, gegebenenfalls Rule ID). Nicht für jede Spalte neue Codes erfinden; strukturierte Resultate/Rule IDs bei nötiger Detailtiefe. Beispiel Rust-Fehlerkategorien:

```rust
pub enum DatabaseError {
    ManifestMismatch,
    RelationshipViolation,
    StalePublication,
    SchemaMismatch,
    LeaseConflict,
    InvalidLifecycleTransition,
    TransactionRollback,
    ConstraintViolation,
    ConnectionFailure,
    UnexpectedDatabaseError,
}
```

Originale Db2-Diagnose als Error Source erhalten, keine Fehlermeldungen für Entscheidungslogik parsen. Retry nur explizit klassifizierter Fehler, bounded und auf ganzer Unit of Work; stale generation braucht neuen Plan, ungültige Quelle/Schema keine blinden Retries. Verlust der Commit-Antwort zunächst reconciliieren (Import-Digest/Status/Pointer/Receipt).

**Akzeptanztests:**
- [ ] Alle eigenen States haben dokumentierte Kategorie.
- [ ] Kein Parsing von englischem Diagnose-Text.
- [ ] Unknown Db2-Fehler bleiben diagnostizierbar.
- [ ] Retry nur bei festgelegten wiederholbaren Fehlern.
- [ ] Reconciliation nach unklarem Commit-Ergebnis.
- [ ] Concurrent/multiple Validation Failures verletzen keinen zugesicherten Fehlervertrag.

### DB-21 — Effektive Berechtigungen und Invarianten (P1, MUST FIX)

**Befund:** CHADDRM (Owner), CHADDRW (Import Writer), CHADDRR (Reader) sind gute Trennung; Writer erhält kein reguläres UPDATE/DELETE auf Rohdaten. Effektive Rechte können durch PUBLIC, Gruppen/Rollen, Authorities, Owner/Definer-Kontext, Utility Packages, OS-Identität und Provisioning erweitert sein. GRANT-Statements allein beweisen Least Privilege nicht.

**Fix:** Verbindliche Capability Matrix; bestehende authorize/provision-Skripte und tatsächlich qualifizierte Instanz prüfen. Tests mit den realen technischen Identitäten, nicht als Owner simulieren. Audit von Zugriffsänderungen. Owner kann DDL verändern; «immutable» bedeutet Schutz unter vorgesehenen Anwendungsrechten und kontrollierter privilegierter Administration.

| Capability | Reader | Writer | Owner |
| --- | --- | --- | --- |
| Publizierte Views lesen | Ja | Nur soweit notwendig | Ja |
| Rohdaten lesen | Nein | Ja | Ja |
| STAGING-Zeilen einfügen | Nein | Ja | Kontrolliert |
| Geschlossene Zeilen ändern/löschen | Nein | Nein | Nur explizite Administration/GC |
| Import öffnen/fehlschlagen/publizieren | Nein | Ja, Procedures | Kontrolliert |
| Edition aktivieren/retire | Nein | Nein | Ja, kontrolliert |
| Pointer direkt ändern | Nein | Nein | Nur definierter Prozess |
| Audit oder Ledger manipulieren | Nein | Nein | Nur definierte Migration/Admin-Prozesse |
| Migrationen anwenden | Nein | Nein | Ja |

**Akzeptanztests:**
- [ ] Reader kann keine Rohdaten lesen oder schreiben, Importe öffnen oder verwalten.
- [ ] Writer kann keine publizierten Daten ändern/löschen.
- [ ] Writer kann weder manage_edition ausführen noch Pointer/Audit/Ledger direkt manipulieren.
- [ ] PUBLIC und Gruppen haben keine unerwarteten Rechte.
- [ ] Privilegien nach jeder unterstützten Migration gleichwertig bzw. explizit versioniert.
- [ ] Native IMPORT erhält nur dokumentierte, erforderliche Utilities und Catalog Reads.

## 9. Performance und Wartbarkeit

### DB-22 — Tabellenweite Locks und Lock-Reihenfolge (P2, SHOULD FIX / qualifizieren)

**Betroffen:** publish in 002/006, Lifecycle und GC.

**Befund:** Neun SHARE TABLE LOCKs in fester Reihenfolge frieren alle Eingangstabellen ein, auch wenn nur ein Attempt geprüft wird. Zuverlässig, aber grob. Publikation/Recovery/Management/Lease-Operationen können unterschiedliche Objekt-Reihenfolgen haben. Nicht ohne Beweise durch feingranulare Locks ersetzen.

**Fix:** Dokumentiertes Locking-Protokoll plus tatsächliche Db2-Analyse (Intents, Isolation, Lock Escalation, offene Native IMPORT-Transaktionen). Control Lock nur für kurze Lifecycle-Transitions. Einheitliche, deadlockarme Reihenfolge; ggf. begrenzter gesamter Transaction Retry. Optional langfristig editionsbezogener Freeze; ein neuer VALIDATING-Status allein schliesst schon laufende Inserts nicht aus.

| Operation | Zu prüfende Synchronisationsobjekte |
| --- | --- |
| begin_import | Pointer, Attempt |
| record_import_build | Control Lock, Lease, Attempt |
| Staging INSERT | Datentabelle, Attempt |
| publish | Datentabellen, Attempt, Control Lock/Pointer |
| manage_edition | Control Lock, Pointer, Attempts, Lease |
| Recovery/GC | Control Lock, Lease/Retention, Attempts/Datentabellen |

Tabelle ist Analysegrundlage, keine bewiesene Lock-Reihenfolge.

**Akzeptanztests:**
- [ ] Dokumentierte Lock-Wait-/Publication-Budgets.
- [ ] Reader-Latenz während Publication gemessen.
- [ ] Native IMPORT und Publish korrekt synchronisiert.
- [ ] Deadlock-/Timeout-Pfade nachvollziehbar behandelt.
- [ ] Recovery/GC folgen demselben Locking-Vertrag.

### DB-23 — Mehrfachscans und Performance Budget (P2, SHOULD FIX)

**Befund:** r04, r06, r08 können pro Regel mehrfach gescannt werden (Orphans, PO box, fehlende Bezeichnungen, Routings). Bei Millionen Zeilen CPU/I/O/Lock-Dauer relevant. RUNSTATS nach Bulk-Insertion existiert bereits und ist beizubehalten.

**Fix:** Zuerst reproduzierbare Db2 EXPLAIN-Pläne und Benchmarks mit repräsentativen Originaleditionen, Kardinalitäten und frischen Statistiken. Keine spekulativen Indizes. Ggf. einfache Audit-Aggregationen in einem Scan zusammenfassen und Rule IDs erhalten:

```sql
SELECT
    COUNT_BIG(
        CASE WHEN hnr IS NULL AND hnra IS NULL THEN 1 END
    ),
    COUNT_BIG(
        CASE WHEN hnr IS NULL AND hnra IS NOT NULL THEN 1 END
    )
INTO missing_count, suffix_only_count
FROM chaddr.r06
WHERE attempt_id = p_id;
```

Konkrete Grenzwerte anhand Zielhardware definieren:

| Vorgang | Metrik |
| --- | --- |
| Full Import | Dauer, rows/s |
| Publish | Validierungsdauer, CPU/I/O |
| Pointer-Switch | Lock-Dauer |
| Exact Address Lookup | p50/p95/p99 |
| Historical Lookup | p95/p99 |
| Storage/Indexes | Bytes/Edition, Maintenance |
| GC | Dauer, Log-/Transaktionsgrösse |

**Akzeptanztests:**
- [ ] Originaledition-Benchmark, reproduzierbare Parameter, warm/cold cache getrennt.
- [ ] Query-Pläne und Statistiken vor/nach Änderungen.
- [ ] Keine Performance-Regression über genehmigtem Budget.
- [ ] Identische fachliche Validierungsergebnisse.

### DB-24 — Redundante Procedure-Definitionen (P2, SHOULD FIX)

**Befund:** record_import_build und manage_edition werden in 005, 006 und 007 vollständig ersetzt, teilweise nur wegen Versionsnummer. Das ist in unveränderlichen Forward Migrations legitim, birgt aber Regressionen durch Copy/Paste sicherheitskritischer Regeln.

**Fix:** Bevorzugt gemeinsame Compatibility Assertion (z. B. assert_import_compatibility) und echte Vertrags-/Upgrade-Tests. Falls weitere Routinen häufig ersetzt werden, kanonische Definitionen und deterministischen Forward-Migration-Generator erwägen. Keine zweite unabhängig manuell gepflegte Source of Truth, kein unmotiviertes Generator-Framework.

```text
db/
    migrations/
        001_directory.sql
        ...
        008_integrity_hardening.sql
    definitions/
        procedures/
            publish.sql
            manage_edition.sql
            record_import_build.sql
        views/
        triggers/
    tools/
        generate_migration
        verify_definitions
    tests/
        upgrade/
        concurrency/
        invariants/
```

Nur übernehmen, wenn dies zu vorhandener Repository-Struktur passt.

**Akzeptanztests:**
- [ ] Historische Migrationsbytes unverändert.
- [ ] Falls Generator verwendet: deterministische Ausgabe.
- [ ] Effektive Definitionen entsprechen kanonischer aktueller Definition.
- [ ] Compatibility Policy schwächt keine Lifecycle-Invariante ab.
- [ ] Diff zeigt konkrete fachliche Änderung, nicht unnötigen Rewrite.

### DB-25 — SELECT * in Reader Views (P2, SHOULD FIX)

**Betroffen:** h00–h08, v00–v08.

**Befund:** r.* koppelt Reader-Vertrag an physische Tabellenstruktur. Db2 kann Spalten bei View-Erstellung expandieren; spätere Neudefinition/Revalidierung nicht als stabilen Schnittstellenvertrag voraussetzen. Neue interne Metadaten sollen nicht implizit exponiert werden.

**Fix:** Explizite Spaltenlisten und stabiler View-Vertrag; Beispiel v01 inklusive vorgeschlagenem Pointer-Guard aus DB-06:

```sql
CREATE OR REPLACE VIEW chaddr.v01 AS
SELECT
    r.attempt_id,
    r.record_no,
    r.ONRP,
    r.BFSNR,
    r.PLZ_TYP,
    r.POSTLEITZAHL,
    r.PLZ_ZZ,
    r.GPLZ,
    r.ORTBEZ18,
    r.ORTBEZ27,
    r.KANTON,
    r.SPRACHCODE,
    r.SPRACHCODE_ABW,
    r.BRIEFZ_DURCH,
    r.GILT_AB_DAT,
    r.PLZ_BRIEFZUST,
    r.PLZ_COFF,
    r.K_ONRP,
    r.K_BFSNR,
    r.K_BRIEFZ_DURCH,
    r.POSTAL6
FROM chaddr.r01 r
JOIN chaddr.publication p
    ON p.edition_id = r.attempt_id
JOIN chaddr.attempt a
    ON a.attempt_id = r.attempt_id
WHERE a.state = 'PUBLISHED'
    AND a.retired_at IS NULL@
```

Spaltennamen, Typen, Reihenfolge, Nullability und benötigte Grants als Contract testen; analog übrige Views. Breaking Changes nur bewusst.

**Akzeptanztests:**
- [ ] Expliziter Spaltenvertrag für alle Reader Views.
- [ ] Neue interne Rohdatenspalte verändert Reader-Vertrag nicht.
- [ ] Historical/current Schnittstellen konsistent.
- [ ] Keine unerwartete Offenlegung von Metadaten.
- [ ] Breaking Change wird durch Kompatibilitätsprüfung erkannt.

## 10. Testing, Reproduzierbarkeit und zusätzliche Findings

### DB-26 — Upgrade-Testmatrix (P1, MUST FIX)

**Befund:** README dokumentiert bestehende Live-Tests, u. a. Unique Violation, ungültige Relations/Positionen/Codes, stale predecessor, post-publication insert, Sichtbarkeit committeter Daten, Lock Timeout, Prozesskill. Ein Fresh Install allein genügt dennoch nicht; vorhandene Testabdeckung erst inventarisieren. Jede unterstützte Upgrade-Version inklusive realistischer Zustände testen.

**Fix:** Für Zielversion N je unterstützte Ausgangsversion 0...N-1: historisches Schema frisch aufsetzen, gültige Daten mit damaligem Regelstand erzeugen, anwendbare Zustände erzeugen, Upgrade ausführen, Daten/Manifest/Rechte/Invarianten verifizieren und Migration erneut ausführen. Nicht unterstützte Pfade explizit ablehnen.

| Ausgangszustand | Verpflichtende Tests, sofern anwendbar |
| --- | --- |
| Leer | First install und Upgrade ohne Editionsdaten |
| PUBLISHED aktiv | Daten, Pointer, Reader erhalten |
| Retained historische Editionen | Historische Abfragen und Reaktivierung |
| FAILED | Diagnosen, Retention, keine reguläre Sichtbarkeit |
| STAGING | Preflight/kompatible kontrollierte Behandlung |
| Bulk Lease | Recovery bzw. explizite Upgrade-Ablehnung |
| RETIRED | Evidence erhalten, keine unerlaubte Reaktivierung |
| Laufende Reader | Definierte Transaktions-/Cutover-Semantik |

Zusätzliche Testklassen: DDL (PK/FK/CHECK/Generated Columns), Unit (Parser), Integration (live Db2), Contract (Reader/Writer), Concurrency (zwei Sessions mit Synchronisationspunkten), Recovery/Fault Injection (kill, reconnect, unknown commit), Security (reale Identitäten), Property-based (Format/Invarianten), Mutation Testing (gezielte Entfernung einer Regel muss negativen Integrationstest rot machen), Performance (Originaledition). Kein unkontrolliert zufälliges Sleep-basierendes Concurrency-Testdesign.

**Akzeptanztests:**
- [ ] Fresh Install und jeder offiziell unterstützte Upgrade-Pfad.
- [ ] Reapply unverändert; veränderte Migrationsdatei wird abgelehnt.
- [ ] Unveränderte fachliche Daten und erwartete historische Evidence.
- [ ] Keine unzulässigen Rechte/Schemaverträge nach Upgrade.
- [ ] Tests auf dedizierter Testdatenbank; Engine und Umgebung qualifiziert.
- [ ] Negative Tests werden durch absichtliche relevante Invariantenverletzung nachweislich rot.

### DB-27 — Migrationen und aktiver Betrieb (P1, MUST FIX)

**Befund:** Serialisierung konkurrierender Migrationen via Ledger verhindert nicht automatisch Überschneidungen mit Import/Reader/GC. Prüfe die bereits dokumentierten Cutover-Rehearsals für 006/007.

**Fix:** Für jede Migration expliziten Kompatibilitäts- und Deployment-Vertrag wählen: online kompatibel, kontrollierte Quiescence oder Wartungsfenster. Aktive inkompatible Importer vor Migration ausschliessen bzw. kontrolliert beenden und offene Attempts reconciliieren. Reader-Kompatibilitätsprofile, wiederaufnehmbare Migrationen, Lock Timeout und Health Check definieren; keine stillen Downgrades.

**Tests:**
- [ ] Alte inkompatible Writer können nach Cutover nicht publizieren.
- [ ] Laufende Reader entsprechen dokumentiertem Vertrag.
- [ ] Zwei parallele Migrationsrunner werden serialisiert.
- [ ] Unterbrochenes Upgrade wird sicher fortgesetzt oder meldet den Zustand.

### DB-28 — Retention fehlgeschlagener Attempts (P1, MUST FIX)

**Befund:** FAILED kann bereits Millionen Zeilen enthalten. Unbegrenzte Retention kann Storage erschöpfen.

**Fix:** Dokumentierte, konfigurierbare Aufbewahrung, Quoten/Monitoring und explizite GC für FAILED-Rohdaten. Metadaten/Diagnosen/Receipts erhalten. Keine blinde Löschung von attempt (Referenzen und Historie beachten). Kein Löschen laufender/geschützter Attempts.

**Tests:** [ ] Cleanup alter FAILED; [ ] active/STAGING/protected unverändert; [ ] Diagnosen bleiben; [ ] Idempotenz; [ ] Storage-Limit-/Low-space-Verhalten.

### DB-29 — Wiederaufnehmbare Garbage Collection (P1, MUST FIX)

**Befund:** RETIRE löscht keine Rohdaten. Vollständige Löschung mehrerer Millionen Datensätze kann grosse Transaktionen erzeugen.

**Fix:** Retired → Purging → Purged als GC-Lifecycle (separat von attempt.state, sofern nötig), geschützte Ziel-ID und aktuelle Generation prüfen. Begrenzte Transaktionen/Batches, Logs und Lock Budget; nach Abbruch fortsetzbar. Pointer, Vorgängerschutz, laufende Reader und Lease-Protokoll berücksichtigen. Beabsichtigte Garbage Collection separat genehmigen und auditieren.

```mermaid
stateDiagram-v2
    [*] --> Retained
    Retained --> Retired
    Retired --> Purging
    Purging --> Purging : Next batch
    Purging --> Purged : All rows removed
```

**Tests:** [ ] Abbruch nach Batch; [ ] Resume; [ ] wiederholte GC; [ ] geschützte Editionen bleiben; [ ] historische Evidence erhalten; [ ] keine Reaktivierung während/nach Purge.

### DB-30 — Attempt- vs. Editionsidentität (P2, SHOULD FIX)

**Befund:** attempt_id ist Importversuchs-ID und nach erfolgreicher Publikation zugleich Editions-ID. Sinnvoll, aber begrifflich/API-seitig verwechselbar.

**Fix:** Dokumentierte Zustandssemantik, gegebenenfalls Rust-Newtypes:

```rust
pub struct AttemptId(pub i64);
pub struct EditionId(pub i64);
pub struct PublicationGeneration(pub u64);
```

EditionId nur über geprüften publizierten Attempt erzeugen (in finaler Rust-Implementierung private Felder/validierte Konstruktoren statt frei konstruierbarer pub-Felder). Keine neue physische Tabelle nur für dieselbe Identität.

**Tests:** [ ] STAGING/FAILED nicht als Edition konvertierbar; [ ] APIs nutzen passenden ID-Typ; [ ] DB-Identität bleibt erhalten.

### DB-31 — Fachliche und technische Zeitsemantik (P1, MUST FIX)

**Befund:** effective_date, created_at, published_at, retired_at sind unterschiedliche Zeitkonzepte. Zeitstempel ohne expliziten UTC-/Darstellungsvertrag können bei Release-/Operations-Umgebungen uneindeutig werden.

**Fix:** Fachliches Datum separat; technische Ereigniszeitpunkte mit einheitlicher UTC-Konvention, definierter Genauigkeit und explizitem Db2/OS/ODBC/Rust-Vertrag. Keine künstliche Zeitzone historischer Werte ohne Beleg.

**Tests:** [ ] UTC-Konvention; [ ] Zeitzonenwechsel/DST; [ ] Round-trip SQL/Rust; [ ] Kalenderdatum unabhängig von technischer Zeitzone.

### DB-32 — Quelllänge und SQL-Speichergrenze (P1, MUST FIX)

**Befund:** ORTBEZ18 VARCHAR(72), ORTBEZ27 VARCHAR(108), STRBEZK VARCHAR(140), STRBEZL VARCHAR(240) könnten bewusst UTF-8-Kapazität bereitstellen. Byte-Speichergrenze ist aber nicht notwendigerweise fachlich zulässige Zeichen-/Feldlänge.

**Fix:** Source Dictionary mit Originalfeldlänge, Längeneinheit, Source Encoding, Datenbank-Encoding, SQL-Speichergrenze und tatsächlicher fachlicher Maximallänge. Parser erzwingt ursprüngliche Spezifikation. Db2-String-Units und konkrete Datenbankkonfiguration verifizieren.

**Tests:** [ ] ASCII/mehrbyte Unicode an exakten Grenzen; [ ] zu lange/zu kurze Felder; [ ] kein Truncation/Encoding-Verlust; [ ] SQL- und Parser-Vertrag konsistent.

### DB-33 — Mehrfache Akquisition desselben Artefakts (P2, SHOULD FIX)

**Befund:** input_source ist 1:1; identische Wiederholung akzeptiert nur identischen source_name/Grössen; dasselbe Archiv kann später unter anderem lokalem Namen bereitgestellt werden. Content Identity != Acquisition Identity.

**Fix:** Produktvertrag zuerst: input_source als ursprüngliche Akquisition (einfach, Empfehlung wenn ausreichend) oder alle beobachteten Akquisitionen. Nur bei nachgewiesenem Bedarf zusätzliche 1:n Acquisition Receipts mit verifizierter Content Identity und unveränderlichen Fakten. Nicht ursprüngliche Provenienz überschreiben.

**Tests:** [ ] Identische Registrierung idempotent; [ ] widersprüchliche Fakten abgelehnt; [ ] identischer Inhalt unter neuem lokalem Namen gemäss gewählter Policy; [ ] historische Informationen bleiben.

### DB-34 — SQL-Migrationsparser (P1, MUST FIX)

**Befund:** Statement Terminator @ ermöglicht interne Semikolons in SQL PL. Naives Splitten an jedem @ wäre nicht robust; tatsächlichen Runner zuerst prüfen. Checksum muss auf denselben unveränderten Artefaktbytes beruhen, aus denen SQL ausgeführt wird.

**Fix:** Dokumentierte SQL-Syntax-/Delimiter-Verarbeitung, Strings/escaped quotes/Kommentare respektieren; Fehler bei ungültigem Skript, doppelten Versionsnummern, fehlenden oder unerwarteten Terminatoren explizit. Gepinnte Dateireihenfolge. DDL und Ledger konsistent und transaktional anwenden; reale Engine-Verhalten bei Fehlern/Reapply prüfen.

**Tests:** [ ] Multiline SQL PL; [ ] Kommentare; [ ] String-Literale inkl. @ und ; sowie Escapes; [ ] fehlende/doppelte Terminatoren gemäss Vertrag; [ ] doppelte/ungültige Version; [ ] Checksum-Mismatch vor DDL; [ ] Failure erzeugt keinen inkonsistenten Ledger.

## 11. Konzeptionelles Zielmodell

Das folgende Modell ist ein Vorschlag, keine Vorgabe, sämtliche zusätzlichen Tabellen einzuführen. Bestehende Mechanismen bevorzugen. record_data fasst die vorhandenen r00–r08 konzeptionell zusammen und ist keine neu vorgeschlagene physische Tabelle.

```mermaid
erDiagram
    attempt ||--o| input_source : provenance
    attempt ||--o| bulk_lease : owns
    attempt ||--o{ validation_run : validated_by
    attempt ||--o{ record_manifest : describes
    attempt ||--o{ lifecycle_event : lifecycle
    attempt o|--o| publication : selected
    attempt o|--o{ edition_change : previous
    attempt ||--o{ edition_change : current
    attempt ||--o{ record_data : contains
    validation_run ||--o{ validation_result : produces
    attempt {
        BIGINT attempt_id PK
        CHAR archive_sha256
        CHAR member_sha256
        DATE effective_date_value
        BIGINT previous_id FK
        BIGINT expected_generation
        VARCHAR state
        VARCHAR importer_version
        INTEGER import_schema
        TIMESTAMP retired_at
    }
    publication {
        SMALLINT slot PK
        BIGINT edition_id FK
        BIGINT generation
    }
    bulk_lease {
        SMALLINT slot PK
        BIGINT attempt_id FK
        CHAR owner_token
        BIGINT fencing_token
        TIMESTAMP acquired_at
    }
    validation_run {
        BIGINT validation_run_id PK
        BIGINT attempt_id FK
        INTEGER ruleset_version
        TIMESTAMP executed_at
        VARCHAR purpose
    }
    validation_result {
        BIGINT validation_run_id PK,FK
        VARCHAR rule PK
        VARCHAR severity
        BIGINT occurrences
    }
    record_manifest {
        BIGINT attempt_id PK,FK
        SMALLINT record_type PK
        BIGINT expected_count
        CHAR canonical_sha256
    }
    lifecycle_event {
        BIGINT event_id PK
        BIGINT attempt_id FK
        VARCHAR event_type
        VARCHAR actor
        VARCHAR reason
        TIMESTAMP event_at
    }
```

| Plane | Verantwortung | Objekte |
| --- | --- | --- |
| Read Plane | Stabile, versionsgebundene Reader-Schnittstellen | editions, v00–v08, h00–h08, reader_manifest |
| Data Plane | Originalgetreue, editionsbezogene Rohdaten | r00–r08 |
| Control Plane | Lifecycle, Locks, atomare Pointer-Wechsel | attempt, publication, bulk_lease, edition_change |
| Evidence Plane | Provenienz, Prüfung, Audit | input_source, audit bzw. validation_run/result, record_manifest, lifecycle_event |
| Schema Management | Versionierung, Kompatibilität, Katalog-Integrität | schema_migration, Compatibility Policy, Catalog Verification |

## 12. Verbindliche Invariant Matrix

Jede Invariante erhält stabile ID, fachlichen Vertrag, Verantwortlichkeit und konkrete Testreferenzen. Vor der Implementierung mit Anforderungen abgleichen; die folgende Matrix enthält Zielinvarianten, nicht nur bereits technisch erzwungene Regeln.

| Invariante | Durchsetzung | Verifikation |
| --- | --- | --- |
| INV-001: Jede Rohdatenzeile gehört zu Attempt | FK | Constraint test |
| INV-002: Quellschlüssel je Edition eindeutig | Composite PK | Duplicate test |
| INV-003: Genau ein Publication Slot | PK, CHECK, Guard | Integration test |
| INV-004: Aktive Edition PUBLISHED und retained | Procedure/Trigger | Lifecycle test |
| INV-005: Keine Änderung geschlossener Attempts durch Writer | Grants, Trigger | Security test |
| INV-006: Vollständige eindeutige Quellpositionen | Publication checks | Property / integration test |
| INV-007: Fachliche Referenzen vollständig bei Publikation | Procedure | Negative integration tests |
| INV-008: Daten entsprechen verifizierter Quelle (falls gefordert) | Content reconciliation | Tampering test |
| INV-009: Publikation vollständig atomar | SQL PL, transaction contract | Fault injection |
| INV-010: Stale Publication Generation erkannt | Generation CAS | Concurrency/ABA test |
| INV-011: Höchstens eine gültige Bulk Lease | Singleton PK/protocol | Concurrency test |
| INV-012: Recovery schliesst alte Writer aus | Recovery/fencing protocol | Process kill test |
| INV-013: Produktionspublikation mit Provenienz | Procedure | Negative test |
| INV-014: Kompatibler Importer | Procedure/manifest | Compatibility test |
| INV-015: Retired Editions nicht regulär lesbar (gewählter Vertrag) | Views/retention | Reader test |
| INV-016: Aktive/geschützte vorige Edition bleibt erhalten | Lifecycle/GC | Retention test |
| INV-017: Ein Reader-Request — eine Edition | Transaction/pinning | Concurrency test |
| INV-018: Unbekanntes Schema abgelehnt | Exact manifest | Upgrade test |
| INV-019: Relevanter Schema Drift erkannt | Catalog verification | DDL tampering test |
| INV-020: Historische Validation Evidence nachvollziehbar | Ruleset/evidence version | Migration test |
| INV-021: Admin-Aktionen nachvollziehbar | Lifecycle events / operations audit | Audit test |
| INV-022: Historische Migrationen unverändert | SHA-256 ledger, CI | Integrity test |
| INV-023: Stabile Reader-Schnittstellen | Explicit views | Contract test |
| INV-024: Least privilege | Grants, authority policy | Role tests |
| INV-025: Source Format inkl. Datums-/Sentinel-/Längenvertrag | Field spec, parser, SQL | Property/negative tests |
| INV-026: Lifecycle-Operationen serialisiert | Shared control protocol | Concurrency test |
| INV-027: Failed/retired GC sicher wiederaufnehmbar | Retention/GC protocol | Recovery test |
| INV-028: Upgrade und Betrieb kompatibel | Cutover contract | Upgrade/concurrent-reader test |

Beispiel als maschinenlesbare Invariantenreferenz (existierende Projektkonventionen bevorzugen):

```yaml
id: INV-010
statement: >
    A publication must fail if the publication
    generation has changed since the import started.
enforced_by:
    - chaddr.publication.generation
    - chaddr.attempt.expected_generation
    - chaddr.publish
verified_by:
    - test_publish_rejects_stale_generation
    - test_publish_rejects_aba_transition
    - test_publish_accepts_unchanged_generation
```

## 13. Forward-Migration-Strategie und Implementierungsplan

001–007 nach Anwendung byte-identisch belassen. Nicht alle Findings in einen grossen Refactoring-Commit packen. Folgende Aufteilung ist eine Diskussionsgrundlage, keine vorhandenen Dateien oder zwingende Nummerierung:

| Vorschlag | Inhalt |
| --- | --- |
| 008_control_plane_integrity.sql | Atomarität, Publication Generation, Pointer-Schutz, Lease-Synchronisierung |
| 009_import_contract.sql | Verpflichtende Provenienz/Build-Metadaten, Replay-Verifikation |
| 010_edition_lifecycle.sql | Retirement-Vertrag, Lifecycle Events, Recovery, GC |
| 011_source_integrity.sql | Typisierte Datumswerte, Lexikalregeln, Sentinel Contracts |
| 012_validation_evidence.sql | Ruleset-Versionen, Validation Runs und Content Reconciliation |
| 013_reader_contract.sql | Explizite Views und Compatibility Contract |

Jede Migration als zusammengehörige Änderung mit Rust-Aufrufer, Nix-Integration, Tests, Rechteverifikation, Docs und Deployment-Plan. Kein künstliches Aufteilen, wenn ein atomarer Release aus fachlichen Gründen notwendig ist.

### Phase 0 — Baseline und Verträge

- Aktuellen Stand, AGENTS.md, Anforderungen, Existing Docs/ADRs, Tests, Nix-Infrastruktur und Migration Receipts inventarisieren.
- Alle Findings klassifizieren und konkrete Evidenz liefern; bestehende Fixes nicht duplizieren.
- Invariant Matrix, Lifecycle- und Kompatibilitätsvertrag verabschieden.
- Charakterisierungstests für bisheriges Verhalten.
- Offene Entscheidungen: Retirement-Sichtbarkeit, Chronologie nach Rollback und gleiche effective_date, Produktionsprovenienz verpflichtend?, Quelltreue-Nachweis, Recovery-Policy, unterstützte Upgrade-Versionen.

### Phase 1 — Transaktionale Integrität

DB-01, DB-02, DB-03, DB-12. Regressionstests zunächst rot reproduzieren. Atomare Procedures, Generation/CAS, Control Lock, Pointer Guards. Gemeinsames Lock-Protokoll vor zusätzlichen Locks.

### Phase 2 — Import und Recovery

DB-04, DB-05 (entsprechend Entscheidung), DB-09, DB-10, DB-11, DB-28, DB-29, DB-33. Existierende Receipts und Reconciliation erweitern. Vollständiges Replay-/Commit-/Failure-Verhalten. Retention und GC nur kontrolliert und nach Freigabe.

### Phase 3 — Reader und Deployment

DB-06, DB-13, DB-14, DB-15, DB-21, DB-25, DB-27, DB-34. Schema-Vertrag, Catalog Check, Edition Pinning, Security und Cutover. Teilweise bereits umgesetzt möglich.

### Phase 4 — Fachliche Validierung

DB-07, DB-08, DB-16, DB-17, DB-18, DB-31, DB-32. Offizielle Formatspezifikation und vorhandenes Dictionary als Source of Truth. Kein unbelegtes Verwerfen gültiger historischer Daten.

### Phase 5 — Langfristiger Betrieb und Wartbarkeit

DB-19, DB-20, DB-22, DB-23, DB-24, DB-26, DB-30. Fehlerkatalog, Audit, Performance-Budgets, Refactoring, Testmatrix. Upgrade-/Security-/Concurrency-Tests aus DB-26 begleiten bereits alle vorherigen Phasen.

### Migration Preflight (für jede Änderung)

- [ ] Bestehende Editionen, offene Attempts, Lease, Retired/Failed und historische Evidence inventarisiert.
- [ ] Auswirkungen neuer Constraints auf vorhandene Daten analysiert.
- [ ] Keine unbekannte historische Generation, Provenienz, Zeitsemantik oder Validation Version erfunden.
- [ ] Vorhandene problematische Daten explizit melden; keine stillen Korrekturen/Löschungen.
- [ ] Client-/Schema-Kompatibilitätsmatrix und Cutover dokumentiert.
- [ ] Upgrade auf dedizierter repräsentativer Datenbank oder genehmigter Testkopie geprobt.
- [ ] Backup und Restore qualifiziert, Recovery-Plan vorhanden.
- [ ] Migration und Reapply mit exakten historischen Checksums geprüft.

## 14. Nix und Quality Gates

Die vorhandenen Flake-/Just-/CI-Konventionen verwenden und nur bei Bedarf erweitern. Folgende Befehle sind **vorgeschlagene Projekt-Schnittstellen**, keine automatisch von Nix oder dem Repository bereitgestellten Apps.

```bash
nix run .#check
nix run .#check-sql
nix run .#check-migrations
nix run .#test-db-invariants
nix run .#test-db-concurrency
nix run .#test-db-recovery
nix run .#test-db-upgrades
nix run .#test-db-permissions
nix run .#verify-schema
nix run .#check-docs
```

### Hermetische Offline-Checks

- Formatter, Clippy/Static Analysis, strict warnings und Unit/Property Tests.
- Migrationsnummerierung, Checksum-Unveränderlichkeit, Parser-/Delimiter-Tests.
- Deterministische Artefakt-/Manifest-Generierung.
- SQL-Konventionen, Docs Build/Links und Invariant Matrix/Testreferenzen.
- Identische Kommandos lokal und in CI; keine undeclared Dependencies.
- Gepinnte Flake und Lockfiles; alle Inputs/Fixtures explizit.

### Live-Db2-Qualifikation

- Actual DDL Execution, Constraints, Trigger/Procedure Tests.
- Multi-Connection-Concurrency, Fault Injection, Recovery, lost COMMIT response.
- Schema-Upgrade/Testmatrix, effektive Rechte, Schema Catalog Verification.
- Performance und Kapazität mit repräsentativen Originaleditionen.

Nix allein macht eine externe Db2-Instanz nicht hermetisch. Engine/Fixpack, Encoding, Isolation, relevante Server-Konfiguration, ODBC-Version, Testdaten, Hardware/Benchmark-Parameter und Testidentitäten müssen separat festgelegt werden. Destruktive Fixtures technisch auf dedizierte Testdatenbanken begrenzen. Keine Zugangsdaten in Repository, Nix Store oder Logs.

## 15. Definition of Done

- [ ] Alle betroffenen Invarianten identifiziert und mit Anforderungen abgeglichen.
- [ ] Fachliche Spezifikation explizit und widerspruchsfrei.
- [ ] Konkreter reproduzierter Befund bzw. belegte Risikobewertung.
- [ ] Historische Migrationen unverändert, neue Migration kohärent.
- [ ] Fresh Install sowie alle unterstützten Upgrade-Pfade auf realer Db2-Engine geprüft.
- [ ] Historische Daten, Audit und Provenienz korrekt erhalten.
- [ ] Fehlerpfade rollen fachliche Teiloperationen zurück.
- [ ] Concurrency-Tests und Race-Condition-Tests erfolgreich.
- [ ] Recovery nach Prozessabbruch und unklarem Commit getestet.
- [ ] Effektive Berechtigungen mit realen Reader-/Writer-Identitäten geprüft.
- [ ] Migration Ledger und relevante Schemaobjekte verifiziert.
- [ ] Reader-Kompatibilität und Edition Pinning geprüft.
- [ ] Performance-Auswirkungen gemessen oder nachvollziehbar als irrelevant belegt.
- [ ] Invariant Matrix, ADRs und Docs aktualisiert.
- [ ] Nix-basierte statische Quality Gates erfolgreich.
- [ ] Unabhängiges Review der Änderung und des tatsächlichen Diffs.
- [ ] Keine abgeschwächten Tests, Constraints, Permissions oder Quality Gates.
- [ ] Keine spekulativen Abstraktionen oder unaufgeforderten Änderungen.
- [ ] Alle ausgeführten und nicht ausgeführten Checks mit Resultaten dokumentiert.
- [ ] Annahmen, verbleibende Risiken, Abweichungen und offene Entscheidungen explizit.

## 16. Abschlussbewertung

Die grundlegende Architektur beibehalten; zunächst die absicherbaren Invarianten statt zusätzliche Features priorisieren:

1. **Atomarität:** Ein fehlgeschlagener Import-/Publication-Lifecycle-Schritt darf keine inkonsistente Teiloperation hinterlassen.
2. **Nebenläufigkeit:** Generation/CAS, ABA-Schutz, gemeinsames Locking-Protokoll und kontrollierte Lease-Recovery.
3. **Datenintegrität:** Vollständige Produktionsverträge, korrekte Manifest-Replays, Quelltreue entsprechend Produktanforderung.
4. **Kompatibilität:** Exakte Manifests, Katalogprüfung, definierte Reader-Transaktionen und kontrollierte Migration.
5. **Verifikation:** Maschinenprüfbare Invarianten, echte Failure-/Concurrency-Tests und reproduzierbare Upgrades.

Eine gute Datenbankarchitektur verhindert, dass fehlerhafte Anwendungsclients unzulässige Zustände persistieren, anstatt ausschliesslich darauf zu vertrauen, dass jeder Aufrufer korrekt implementiert ist. Gleichzeitig strukturelle Komplexität nur einführen, wenn ein konkreter Vertrag oder nachweisbarer Fehler sie rechtfertigt.

Dieses Review ist eine statische, vorläufige Analyse, kein live ausgeführtes Db2-Audit. Die Prioritäten und Fixes müssen vor Implementierung anhand des aktuellen Repository-Zustands geprüft werden. Keine Änderungen am ursprünglichen GitHub-Repository wurden im Rahmen dieses Reviews vorgenommen.

