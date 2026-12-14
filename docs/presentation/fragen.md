# 56 Fragen für das Fachgespräch

Die Antworten beziehen sich auf die geprüfte Sortierausgabe und die implementierten Projektentscheide. Die Links unter jedem Themenblock führen zu Code, Messwerten und Originalentscheidungen.

## Auftrag und Quelle

1. **Welche Aussage macht ein positiver Treffer?** Der gewählte Eingang steht in der geprüften Edition mit der angegebenen Orts-, Strassen- und Hauszuordnung. Personen, Eigentum und tagesaktuelle Zustellbarkeit sind andere Fragen.
2. **Was war vorgegeben, was wurde im Projekt entschieden?** Rust, Nix Flakes, IBM Db2 und Rocky Linux sind explizite Vorgaben. Versuchstabellen, eine kurze separate Freigabetransaktion und ein HTTP-Lesedienst sind Architekturentscheide. Für die Schule lag keine originale Bewertungsmatrix vor.
3. **Warum gibt es neun statt acht Typen?** Die acht Grundtypen reichen von 00 bis 07. Die Sortiervariante ergänzt mit 08 die Zustellroute. Die lokale Datei enthält genau diese neun Typen.
4. **Weshalb kann man das Ausgabedatum nicht aus dem Dateinamen ablesen?** Der Datumsanteil des Mitglieds lautet 20261006, der Kopf nennt 20261017 als Gültigkeitsbeginn. Frühere oder anders verpackte Dateien können ähnlich benannt sein.
5. **Sind vier Millionen Zeilen vier Millionen Adressen?** Die 4’094’306 Zeilen verteilen sich auf neun Typen. Typ 06 enthält 1’923’926 Einträge für Gebäude oder Eingänge. Zustellrouten, Aliase und Strassen tragen zur Gesamtzahl bei.
6. **Warum zeigt die Demo eine echte Adresse, das Git-Projekt aber keine kopierte Adressliste?** Die Demo liest das zur Nutzung verfügbare lokale Verzeichnis. Ein Nachweis für die Weiterverbreitung von Daten oder PDF fehlt. Im Repository liegen synthetische Testdaten und abgeleitete Messungen.

[Anforderungen](../requirements.md) · [Datenherkunft und Produkte](../data/discovery.md) · [Profil](../data/edition-20261017.md)

## Rust und Eingabeprüfung

7. **Was passiert, wenn man alles als UTF-8 liest?** 46’117 Zeilen dieser Lieferung sind kein gültiges UTF-8. Ein Decoder mit Ersatzzeichen könnte Namen verändern. Rust dekodiert die Quelle strikt als Windows-1252.
8. **Warum müssen leere Felder erhalten bleiben?** Ihre Position trägt Bedeutung. Bei Typ 06 können Nummer und Zusatz getrennt fehlen. Beim Aufteilen am Semikolon müssen auch leere letzte Spalten erhalten bleiben, sonst stimmen Feldzahl und Zuordnung nicht mehr.
9. **Was gewinnt der Reader durch Borrowing?** Ein Feld zeigt auf die Rohzeile oder den decodierten Text im aktuellen Puffer. Alle Datensätze als eigene Strings aufzubewahren würde mit der Liefergrösse wachsen. Die Leihe endet vor dem nächsten Lesevorgang.
10. **Warum verwendet der Reader eine eigene Methode und keinen gewöhnlichen Iterator über diese Zeilen?** Das Ergebnis leiht Daten passend zur einzelnen veränderlichen Ausleihe von `self`. Ein gewöhnliches `Iterator::Item` könnte diese wechselnde Ausleihdauer nicht in derselben Weise ausdrücken. Innerhalb einer Zeile ist der gewöhnliche Iterator von `split` geeignet.
11. **Was schützt ein eigener Typ für STRID?** Eine Funktion, die `StreetId` verlangt, kann keine `BuildingId` erhalten. Beide passen als Zahlen in denselben Speichertyp. Ihr fachlicher Zweck ist verschieden.
12. **Wozu sind Option und Result gleichzeitig nötig?** `Some` enthält die gelesene Zeile, `None` bezeichnet ein reguläres Ende. `Err` hält die Ursache eines Lesefehlers oder einer ungültigen Zeile. So kann ein Fehler nicht als vollständiger Import gelten.
13. **Wie findet man die Ursache einer zurückgewiesenen Eingabe?** Die Fehlerhierarchie mit `thiserror` trägt etwa Datensatznummer, Feld oder Byteposition und kann einen darunterliegenden I/O-Fehler bewahren. Der Anwender erhält eine Diagnose ohne Abdruck einer vollständigen Adresszeile.
14. **Wodurch bleibt die Dekompression begrenzt?** 64 MiB Archiv, 512 MiB entpackte Daten, 4 KiB je physische Zeile und Prüfungen auf das tatsächliche Stromende. Auch ein ZIP mit einem kleinen deklarierten Wert muss zu den gelesenen Bytes passen.
15. **Kann dieselbe Datei versehentlich unter einem vom Archiversteller gewählten Pfad geschrieben werden?** Der Prüfer akzeptiert einen regulären Eintrag mit flachem, passendem Namen und liest dessen Strom direkt. Die Staging-Dateinamen entstehen aus den neun bekannten Typen.
16. **Warum zwei SHA-256-Werte zusätzlich zur CRC?** Die ZIP-CRC prüft den unkomprimierten Mitgliedsinhalt auf Beschädigung. Ein SHA-256-Wert identifiziert das erhaltene ZIP, ein zweiter die Mitgliedsbytes. Diese Aufteilung macht eine geänderte Verpackung nachvollziehbar.

[Reader](../../src/lib.rs) · [Archiv](../../src/archive.rs) · [Domänentypen](../../src/domain.rs) · [Grenztests](../../tests/inspect.rs)

## Fachmodell und Datenbank

17. **Warum genügt PLZ plus Ortsname nicht als Primärschlüssel?** Selbst bei der Kombination aus PLZ und langem Ortsnamen hat diese Edition eine zusätzliche Zeile mit bereits vorhandener Kombination. ONRP identifiziert die postalische Ortschaft.
18. **Wozu braucht eine Adresse drei verschiedene Schlüssel?** HAUSKEY identifiziert den Eingang. Sein STRID-Verweis führt zur Strasse und deren ONRP zur postalischen Ortschaft. Mit diesen Beziehungen lässt sich die vollständige Adresse ohne unsicheren Namensvergleich rekonstruieren.
19. **Ist die postalische Ortschaft dasselbe wie die politische Gemeinde?** Die Quelle führt beide Objekte getrennt. Die Gemeinde ist über BFSNR erreichbar. Gebäudegenauere politische Zuordnungen gehören zum separaten Produkttyp 12, der in dieser Lieferung fehlt.
20. **Wieso speichert Db2 sowohl die Quellzeichenfolge als auch numerische Schlüssel?** Die Quellwerte erhalten Schreibweise und führende Nullen. Generierte numerische Schlüssel normalisieren die Gleichheit für Identität, Index und Join.
21. **Welche Wirkung hat eine fehlende Elternstrasse?** Eine Gebäudezeile könnte zunächst im privaten Versuch stehen. Beim Publizieren sucht Db2 passende Eltern desselben Versuchs. Fehlt die Strasse, meldet die Prozedur SQLSTATE 75015 und der aktuelle Datenstand bleibt lesbar.
22. **Ist jedes fehlende Feld ein Fehler?** Die Pflichtfeldregeln hängen vom Satztyp ab. Ein Gebäude kann tatsächlich keine Hausnummer und keinen Zusatz haben. Diese erfasste Eigenschaft unterscheidet sich von einer gebrochenen Pflichtbeziehung.
23. **Warum sind Aliase fachlich heikel?** Eine Schreibvariante kann beim Finden helfen, ohne postalisch als eigenständige Adressform zu gelten. Die exakte Prüfung behandelt dokumentierte Ortsaliase und die französischen Alternativnamen in Biel/Bienne nach den Quellenregeln.
24. **Was bewirkt ein Index auf (Versuch, Strasse, Hausnummer, Zusatz)?** Der Optimierer erhält einen möglichen geordneten Zugriffspfad für die Auswahl innerhalb einer bestimmten Edition und Strasse. Ein Filter nur auf dem letzten Feld hat ein anderes Kostenprofil.
25. **Weshalb waren vorhandene Indizes bei der ersten Messung unzureichend?** In CHADDR kannte Db2 die Kardinalitäten zweier grosser Tabellen noch nicht. Nach RUNSTATS sank der Median derselben Validierung von rund 10,4 Sekunden auf 6,6 Millisekunden. Der konkret benutzte Zugriffsplan müsste mit EXPLAIN erhoben werden.

[Schlüssel, Zähler, Beziehungen](../data/edition-20261017.md) · [Schema](../../db/migrations/001_directory.sql) · [Quellregeln](../adr/0001-import-and-publication.md) · [Messbedingungen](../acceptance.md)

## Import, Publikation und Fehlerfälle

26. **Warum werden neun private Dateien erzeugt?** Das Archiv mischt neun Schemata. Die Trennung liefert IBM IMPORT pro Tabelle ein gleichförmiges, gequotetes UTF-8-Format. Das kostet vorübergehend Plattenplatz und ermöglicht genaue Zähler und Dateihashes.
27. **Weshalb kein SQL-INSERT mit einer Netzwerkfahrt je Zeile?** Über vier Millionen einzelne Aufrufe würden zusätzlichen Protokollaufwand verursachen. Der geprüfte native Import lädt Dateien in Gruppen und liefert verwertbare Zähler. Beide vollständigen Ladevorgänge wurden auf echter Db2 gemessen.
28. **Was beweist ein Rückgabecode null des Importwerkzeugs?** Er besagt nur, dass das Werkzeug den Befehl als erfolgreich beendet hat. Zusätzlich müssen gelesen, geschrieben und bestätigt der Sollzahl entsprechen und verworfene Zeilen null sein. Warnungen erhalten eine eigene Behandlung.
29. **Warum wird in Teilpaketen bestätigt, obwohl die Ausgabe insgesamt konsistent sein muss?** COMMITCOUNT begrenzt die Grösse einzelner Schreibtransaktionen. Ein separater Publikationszeiger hält alle unvollständigen Kandidaten von den Lesern fern.
30. **Was geschieht bei einem Unterbruch nach dem ersten Commit?** Bereits bestätigte Zeilen bleiben dem Versuch zugeordnet. Die Recovery prüft den Beleg und den gespeicherten Zustand und markiert einen unterbrochenen offenen Versuch als fehlgeschlagen. CHADDRT behielt im echten Abbruchtest Edition 362.
31. **Was passiert bei einem Verbindungsausfall direkt nach der Freigabe?** Die Antwort kann fehlen, obwohl Db2 bereits bestätigt hat. Der Importer fragt den Zustand erneut ab. Er darf einen bereits veröffentlichten Versuch nicht nachträglich auf fehlgeschlagen setzen.
32. **Was bedeutet Idempotenz hier genau?** Die erneute Einlieferung eines bereits veröffentlichten Archivhashs liefert dessen vorhandene Versuchs-ID. Ein neuer Versuch nach einem Fehlschlag ist möglich. Auf CHADDR und CHADDRT wurde die unveränderte Vollausgabe nochmals eingereicht.
33. **Was passiert bei zwei konkurrierenden Freigaben?** Jeder Versuch merkt sich seinen erwarteten Vorgänger. Nach erfolgreicher erster Freigabe passt dieser beim zweiten nicht mehr. Die veraltete Freigabe wird mit SQLSTATE 75016 zurückgewiesen.
34. **Welche Alternative gäbe es zum Wechsel eines Publikationszeigers?** Man könnte die Leser während einer gesamten Neuladung sperren. Das würde die Antwortzeiten oder Verfügbarkeit vom vollständigen Import abhängig machen. Der gewählte Ansatz benötigt zusätzlichen Platz für mehrere Versuche und vereinfacht den sicheren Wechsel.
35. **Warum sind echte Db2-Tests nötig, obwohl die Komponententests grün sind?** Die realen Treiber, Paketberechtigungen, Sperren und Commit-Grenzen bestimmen das Verhalten. Erst der Test auf Rocky belegte unter anderem gebundene Unicode-Werte, Rollback und die Sichtbarkeit gegenüber einer zweiten Verbindung.

[Importablauf](../../ingest/README.md) · [Publikation](../../db/migrations/002_publication.sql) · [Entscheidung und Abwägung](../adr/0002-db2-delivery.md) · [Zielsystem](../feasibility/db2.md)

## Browser, Betrieb und Beweisführung

36. **Weshalb grenzt die Oberfläche Ort, Strasse und Haus nacheinander ein?** Nach der Ortsauswahl können nur Strassen dieses Ortes sinnvoll sein. Nach der Strassenauswahl gilt dasselbe für Eingänge. Der Server prüft die Zugehörigkeit erneut, unabhängig vom Browser.
37. **Warum wartet die Oberfläche kurz, bevor sie beim Tippen anfragt?** Ein kurzer Zeitraum ohne weitere Eingabe vermeidet Abfragen für jeden Zwischenstand. Bei überholten Anfragen muss die Oberfläche verhindern, dass eine verspätete Antwort aktuelle Vorschläge ersetzt.
38. **Weshalb reicht sichtbarer Text im Browser nicht als Auswahlzustand?** Gleichnamige Orte und gleich beschriftete Häuser können verschiedene Identitäten besitzen. Das Formular hält die ausgewählte ID. Bei Änderung einer übergeordneten Eingabe wird die abhängige Auswahl zurückgesetzt.
39. **Was schützt ein gebundener SQL-Parameter und was bleibt zu tun?** Der Treiber überträgt Benutzereingaben getrennt vom SQL-Text. Längen, gültige IDs und Abhängigkeiten sind weiterhin zu prüfen. Für eine wörtliche Präfixsuche brauchen Prozent und Unterstrich zusätzlich LIKE-Escaping.
40. **Warum schickt der Browser die Edition mit?** Zwischen zwei Dropdown-Anfragen kann sich die aktuell veröffentlichte Ausgabe ändern. Mit der festgehaltenen Version beziehen sich Auswahl und abschliessende Überprüfung weiterhin auf denselben Datenstand.
41. **Woher weiss ein Anwender, ob die Adresse fehlt oder die Datenbank ausgefallen ist?** Eine erfolgreiche Prüfung kann null Kandidaten ergeben. Eine Infrastrukturstörung wird als Fehler gemeldet. Wer einen Timeout als «Adresse fehlt» darstellt, macht eine falsche fachliche Aussage.
42. **Was bringt Nix neben Cargo.lock?** Cargo fixiert Rust-Abhängigkeiten. Die Flake bindet weitere Werkzeuge und Build-Eingaben. Ob Loader, Treiber und Systembibliotheken auf Rocky zusammenpassen, wurde zusätzlich am Ziel getestet.
43. **Weshalb läuft der Webdienst als eigener Benutzer?** Seine Aufgabe ist das Lesen freigegebener Editionen. Schreib- und Migrationsrechte liegen bei anderen Identitäten. systemd startet die Anwendung unter `chaddrr` mit gesetzten Grenzen und Neustartverhalten.
44. **Was bedeutet die gemessene Coverage?** Sie zählt, welche gemappten Produktionszeilen die ausgeführten Szenarien berührt haben. Der Anteil für Inline-Testcode wird separat ausgewiesen. Ein nicht getesteter Fachfall kann dennoch dieselben Zeilen ablaufen wie ein getesteter.
45. **Was ist der Unterschied zwischen einem grünen PR und erzwungenen Statusprüfungen?** Grün belegt, dass die konfigurierte Prüfung für den konkreten Stand bestanden wurde. Erst die geschützte Branchregel verhindert das Zusammenführen bei Rot. Einen roten Lauf, die grüne Korrektur und die tatsächlich wirksame Sperre muss man separat nachweisen.

[HTTP-Anwendung](../../service/src/lib.rs) · [Bedienlogik](../../service/web/directory.js) · [Live-Abnahme](../acceptance.md) · [Aktueller Integrationsstand](../../STATUS.md)

## Installation, Betrieb und Übergabe

46. **Welche Crate kann ein eigener Rust-Client übernehmen?** `swiss-address-client`. Sie nutzt die Protokolltypen und sendet HTTP-Anfragen. Db2-Verbindungsdaten bleiben beim Dienst.
47. **Wie unterscheiden sich `flake.lock` und `Cargo.lock`?** Der Flake-Lock pinnt etwa Nixpkgs und beim Gast den Produktstand. Cargo löst die Rust-Pakete über den eigenen Lockfile auf. Beide betreffen Software und enthalten keine Postausgabe.
48. **Was passiert bei einem Rebuild auf einem leeren Gast?** NixOS installiert Dienst, CLI und Werkzeuge und legt Verzeichnisse an. Fehlende Laufzeitdateien halten den Start zurück. Lizenzannahme, Datenbankanlage und Import bleiben explizite Schritte.
49. **Wie prüft man die Erstinstallation ohne Millionen Datensätze?** Der isolierte Boot-Test prüft den Zustand vor der Initialisierung. Ein gesonderter Test auf dem lizenzierten Gast hat zusätzlich eine leere Db2-Datenbank angelegt und alle sechs Migrationen wiederholt.
50. **Warum genügt der HTTP-Liveness-Test allein nicht?** Er zeigt, dass der Prozess antwortet. Die Bereitschaft prüft den Datenbankzugriff; `published` und `edition` zeigen, ob und welche Ausgabe verfügbar ist.
51. **Weshalb kommt das Db2-Passwort nicht in den Flake?** Ein Flake wird in den Nix Store kopiert. Die geschützte Laufzeitdatei und die systemd-Credential bleiben ausserhalb der öffentlich lesbaren Build-Eingaben.
52. **Woran erkennen wir zwei unabhängige Installationen?** Rocky antwortet mit CHADDR, der NixOS-Gast mit POSTDATA. Jede Instanz besitzt eigene Daten. Der gleiche Archivhash erklärt, warum beide dieselbe fachliche Ausgabe zeigen.
53. **Wieso wird die Dezemberlieferung am 14. Dezember noch nicht importiert?** Der Kopf nennt den 19. Dezember. Der reguläre Import publiziert nach erfolgreicher Prüfung. Bis dahin bleiben Original und geprüfte DEL-Dateien privat.
54. **Was sichert `--expect-active` bei einer Rückschaltung?** Die Operation setzt den erwarteten aktuellen Hash voraus. Hat ein anderer Operator inzwischen umgeschaltet, darf die veraltete Anweisung dessen Auswahl nicht überschreiben.
55. **Beweist ein übereinstimmender Backup-Hash die Wiederherstellbarkeit?** Er belegt unveränderte Bytes nach der Übertragung. Erst der geprüfte Restore unter separatem Namen und die Abfragen von Migrationsstand und Ausgabe zeigen die Nutzbarkeit.
56. **Warum wird auch der Merge-Commit geprüft?** Er hat eine eigene Identität und kann sich beim Zusammenführen ändern. Der Vergleich der Git-Bäume und ein eigener Lauf auf `main` verbinden den geprüften Inhalt mit dem verteilten Stand.

[Installation und Betrieb](../../examples/greenfield/README.md) · [Freigabeverfahren](../../CONTRIBUTING.md#release-procedure)
