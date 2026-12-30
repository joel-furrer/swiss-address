# Lesepfad durch Code und Konfiguration

Dieser Weg folgt einem Gebäude von der Lieferung bis zur Oberfläche. Die Frage links ist der Einstieg für die Codebesprechung. Die letzte Spalte zeigt, wie sich die jeweilige Behauptung überprüfen lässt. Alle Pfade beginnen an der Wurzel des Repositorys.

| Schritt und Leitfrage | Datei, Symbol und Übergabe | Fehlerfall und überprüfbarer Nachweis |
| --- | --- | --- |
| 1. Was verspricht das Projekt? | In [Projektanforderungen](../requirements.md) zuerst Quelle, Veröffentlichung und Suchergebnis lesen. Dann im [Datenprofil](../data/edition-20261017.md) Typ 06, HAUSKEY und STRID suchen. | Kann eine PLZ allein ein Schlüssel sein? Die Tabelle «Key checks» nennt 1’604 zusätzliche Zeilen mit bereits vorgekommener PLZ. |
| 2. Welche Daten gelangen aus dem ZIP heraus? | In [archive.rs](../../src/archive.rs) `visit_archive`, `check_directory`, `DeflateMember` und `DigestReader` lesen. Strukturprüfung und Entpacken enden in der zeilenweisen Inspektion. | Ein unvollständiger DEFLATE-Strom oder eine falsche CRC stoppt den Auftrag. Die Archivtests im selben Modul decken die Grenzen ab. |
| 3. Was bedeutet «eine Zeile ausleihen»? | In [lib.rs](../../src/lib.rs) `SortingReader::next_record` → `read_row` → `decode` verfolgen. Die Lebensdauer der Ausgabe hängt am aktuellen Readerpuffer. | Zu lange Eingabe ohne Zeilenende, verspäteter Lesefehler, fehlender oder zweiter Kopf und Positionsangabe stehen in [tests/inspect.rs](../../tests/inspect.rs). |
| 4. Wo wird aus Text ein Gebäude? | [schema.rs](../../src/schema.rs) lädt mit `SortingSchema` die Felddefinitionen. [record.rs](../../src/record.rs) ordnet per `parse_record` der passenden Variante von `RecordProjection` zu. [domain.rs](../../src/domain.rs) enthält `parse_building`, `StreetId`, `BuildingId` und `PoBoxOffice`. | Ein Nummernfeld mit Buchstaben ist fehlerhaft. Ein leerer optionaler Zusatz dagegen ist möglich. Die unbeschnittenen Originalfelder bleiben über `DirectoryRecord::fields` erreichbar. [Integrationstests](../../tests/inspect.rs) |
| 5. Wie wird daraus ein Ladeformat? | [stage.rs](../../src/stage.rs), `stage_archive`: pro Typ eine private UTF-8-Datei, am Ende ein Manifest. Referenz für Abweichungszähler ist [observations.rs](../../src/observations.rs). | Das letzte fehlerhafte Byte darf kein gültiges Manifest ergeben. UTF-8, eingebettete Anführungszeichen und leere Felder prüft [tests/stage.rs](../../tests/stage.rs). |
| 6. Wer darf was schreiben? | [Migrationscode](../../crates/db2/src/migrations.rs) prüft die Migrationshistorie, [001_directory.sql](../../db/migrations/001_directory.sql) definiert Tabellen, Schlüssel, Indizes, Sichten und Schutz für offene Versuche. [Writer::connect](../../crates/db2/src/lib.rs) prüft Server und Identität und bindet die Steuerparameter. | Eine bereits angewandte Migration mit abweichender Prüfsumme und ein Schreibversuch in eine veröffentlichte Edition werden abgewiesen. [Db2-Prüfablauf](../../db/README.md) |
| 7. Wie gelangt eine Lieferung in Db2? | In [Importcode](../../crates/import/src/lib.rs) `import` → `finish_load` verfolgen. In [bulk.rs](../../crates/import/src/bulk.rs) prüft `load` mit `prefix`, `check_counts` und `check_messages` die Datenübergabe. Anschliessend den Statistikaufruf und [verify::submit](../../crates/import/src/verify.rs) lesen. Die separate Prüfrolle vergleicht die Felder vor der Freigabe. [004_input_provenance.sql](../../db/migrations/004_input_provenance.sql) verknüpft Herkunftsname und Bytezahlen mit dem Versuch. | Ein erfolgreicher Prozessabschluss allein genügt bei IBM IMPORT nicht: Zeilenzähler und Meldungen werden ausgewertet. [Tests der Ladeprüfung](../../crates/import/src/bulk.rs) |
| 8. Wo entscheidet sich die Freigabe? | [009_verified_publication.sql](../../db/migrations/009_verified_publication.sql) bindet die Erstfreigabe an den Prüfbeleg. [010_verified_edition_management.sql](../../db/migrations/010_verified_edition_management.sql) regelt den Wechsel zu einer früheren Edition. | 75015 bei fehlendem Elternobjekt und 75016 bei veraltetem Vorgänger sind live geprüft. Der [Unterbruchtest](../../ingest/test_interruption.py) untersucht einen anderen Fall, nämlich einen Prozessabbruch nach dem ersten Commit. |
| 9. Was liest ein HTTP-Aufruf? | In [service/src/lib.rs](../../service/src/lib.rs) leitet `router` die Anfrage weiter. In [db.rs](../../crates/db2/src/reader/db.rs) `verify_server`, `edition`, `lookup` und `prefix` verfolgen. Das gebundene `attempt` trennt historische Versionen. Für die geführte Auswahl in [cascade.rs](../../crates/db2/src/reader/cascade.rs) `localities` → `streets` → `houses` → `addresses` lesen und die Bindereihenfolge mit [houses.sql](../../crates/db2/src/reader/cascade/houses.sql) vergleichen. | Eine gültige leere Trefferliste, ein ungültiger Parameter und eine nicht verfügbare Datenbank haben verschiedene Antworten. [API-Tests auf der echten Edition](../../acceptance/live_api.py) |
| 10. Wie wird aus Tippen eine Auswahl? | [index.html](../../service/web/index.html), [directory.js](../../service/web/directory.js), [directory.css](../../service/web/directory.css) zusammen lesen. Das HTML benennt Eingabefelder, JavaScript steuert mit `choose`, `clearFrom` und `openMenu` Auswahl und Vorschläge, CSS bestimmt die Darstellung. Im Browser-Netzwerkprotokoll die GET-Anfragen zu einer Auswahl verfolgen. | Nach einem Ortswechsel müssen die abhängigen IDs verschwinden. Während einer langsamen Anfrage erneut tippen und prüfen, welche Vorschläge sichtbar bleiben. [Browserprüfung](../../acceptance/browser.cjs) |
| 11. Wie wird aus dem Checkout ein laufender Dienst? | [flake.nix](../../flake.nix) verbindet Format-, Build- und Testprüfungen. [Deploy-Skript](../../deploy/install.sh) und [Unit](../../deploy/swiss-address.service) bestimmen die aktive Version und die Leseidentität. Der [Forgejo-Workflow](../../.forgejo/workflows/quality.yaml) startet die Projektprüfung auf dem Runner. | Mögliche Fehler treten an verschiedenen Stellen auf: ein Compilerfehler im Build, eine fehlende ODBC-Konfiguration beim Betrieb, ein roter PR-Status in Forgejo. [Reproduktionsbefehle und Ergebnisse](../acceptance.md) |

Drei lohnende Lesestopps für den Vortrag: die Signatur von `next_record`, der Vergleich von `expected_rows` mit der tatsächlichen Menge im Publikationsverfahren und die SQL-Verknüpfung von Haus, Strasse und Ort. Damit lassen sich Speicherlebensdauer, Transaktionsgrenze und fachliche Identität an jeweils einer konkreten Stelle erklären.

## Die neun Crates

Ein Pfeil bezeichnet eine direkte interne Cargo-Abhängigkeit. Die Namen im Diagramm sind die Paketnamen aus den Manifesten. `swiss-address-source` liegt an der Workspace-Wurzel. Das separate Treiberexperiment unter `research/db2` gehört nicht zum Workspace.

```mermaid
flowchart TD
  CLI[swiss-address] --> Import[swiss-address-import]
  CLI --> Source[swiss-address-source]
  CLI --> DB[swiss-address-db2]
  CLI --> Service[swiss-address-service]
  CLI --> Client[swiss-address-client]
  CLI --> Directory[swiss-address-directory]
  Service --> Directory
  Directory --> Source
  Directory --> Config[swiss-address-config]
  Directory --> Protocol[swiss-address-protocol]
  Import --> Source
  Import --> DB
  Service --> DB
  Service --> Config
  Service --> Protocol
  DB --> Config
  DB --> Protocol
  Client --> Protocol
```

| Paket | Einstieg | Woran erkennt man seine Aufgabe? |
| --- | --- | --- |
| swiss-address | [CLI](../../crates/cli/src/main.rs) | Ein Prozess verzweigt nach Unterbefehl in HTTP-Client, Server, Archivprüfung oder Administration. |
| swiss-address-source | [Reader](../../src/lib.rs) | `SortingReader::next_record` liefert ein geliehenes `DirectoryRecord`. Die Domänentypen halten die Schlüssel auseinander. |
| swiss-address-import | [import und recover](../../crates/import/src/lib.rs) | Koordiniert Staging, Ladebeleg, IBM CLP, Statistikpflege und Publikation. |
| swiss-address-db2 | [Schreibzugriff](../../crates/db2/src/lib.rs) und [Lesezugriff](../../crates/db2/src/reader/db.rs) | `Writer::begin` eröffnet einen Versuch. `lookup` liest die passende Edition mit gebundenen Parametern. |
| swiss-address-directory | [Import](../../crates/directory/src/ingest.rs) und [Editionen](../../crates/directory/src/editions.rs) | SQLite und PostgreSQL übernehmen die Quelldaten, die Prüfung und den Versionswechsel in einer Transaktion. |
| swiss-address-service | [serve und router](../../service/src/lib.rs) | Axum ordnet den Pfad einer Operation zu und liefert JSON oder die eingebettete Demo. |
| swiss-address-client | [Client](../../crates/client/src/lib.rs) | Verwendet HTTP; eine Installation auf dem Arbeitsplatz braucht für API-Abfragen keinen IBM-Treiber. |
| swiss-address-config | [Konfiguration](../../crates/config/src/lib.rs) | Bündelt und prüft Betriebsparameter. Das Passwort kommt aus einer Laufzeitdatei. |
| swiss-address-protocol | [Operation und Filters](../../crates/protocol/src/lib.rs) | Gemeinsame Typen und Eingabegrenzen halten HTTP-Client und Dienst kompatibel. |

Im Checkout zeigt `nix develop -c cargo metadata --locked --no-deps --format-version 1` die neun Paketmanifeste und die dort deklarierten Abhängigkeiten. Die externen Bibliotheken sind im Diagramm ausgeblendet.
