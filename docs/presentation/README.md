# SwissAddress im Unterricht

Diese Unterrichtsunterlagen beschreiben den Db2-Pfad. Die englische [Architekturentscheidung](../adr/0005-portable-directory.md) erklärt die zusätzlichen SQLite- und PostgreSQL-Varianten im Entwicklungsstand.

**Einstiegsfrage:** Wie lässt sich eine reale Schweizer Postadresse prüfen, wenn eine Postleitzahl mehrere Ortschaften bezeichnen kann und zwei Eingänge dieselbe Hausbezeichnung tragen können? SwissAddress hält dafür die Schlüssel aus dem Verzeichnis der Post auseinander. Die Anwendung liefert zu einem konkreten Datenstand einen oder mehrere Treffer oder meldet, dass sie keinen findet. Die geführte Auswahl setzt die fachlichen Anforderungen REQ-0011 bis REQ-0013 um. REQ-0014 umfasst die Dokumentation und die Unterrichtsunterlagen.

| Situation | Unterlage |
| --- | --- |
| Ich halte den Vortrag. | [Vortragsablauf und Sprechhinweise für 18 Minuten](vortrag.md) |
| Ich führe die Anwendung vor. | [Geprüfter, lesender Demoablauf mit Ersatzprogramm](demo.md) |
| Ich möchte den Weg eines Datensatzes verstehen. | [Technischer Rundgang vom ZIP bis zum Browser](technik.md) |
| Ich öffne den Quellcode zum ersten Mal. | [Lesepfad mit Symbolen, Fehlerfällen und Tests](lesepfad.md) |
| Ich bereite mich auf Nachfragen vor. | [56 Prüfungsfragen mit Antworten](fragen.md) |
| Ich übe selbst oder brauche einen Spickzettel. | [Übungen mit Erfolgskriterien und Kurzkarte](uebungen.md) |
| Ich möchte die neun Crates einordnen. | [Workspace und Abhängigkeitsgraph](lesepfad.md#die-neun-crates) |
| Mir fehlt ein Fachbegriff. | [Projektglossar](glossar.md) |

### Was die Zahlen bedeuten

Die untersuchte Sortierausgabe gilt ab **17.10.2026** und enthält **4’094’306 Quellzeilen**, darunter **1’923’926 Gebäude- bzw. Eingangseinträge**. Die Zeilenzahl umfasst auch Ortschaften, Strassen, alternative Namen, Zustellinformationen und einen Kopf. In CHADDR ist die gemessene Vollausgabe Versuch 1, in CHADDRT Versuch 362. Eine Versuchsnummer gilt jeweils nur innerhalb ihrer Datenbank. Beide Ausgaben haben denselben Archivhash. [Datenprofil](../data/edition-20261017.md) · [Abnahmenachweise](../acceptance.md)

**Belegt** sind Eigenschaften, die sich am Original, am Quellcode oder am ausgeführten System nachprüfen lassen. **Projektentscheide** wie die begrenzte ZIP-Unterstützung und die getrennte Publikation stehen in den ADRs. **Offen** bleiben die Bewertungskriterien der Schule und die Rechte zur Weiterverbreitung der Originalunterlagen. Die Demo liest Beispiele aus der eigenen Installation. Die Dokumentation enthält daraus keine kopierten Adresszeilen. [Anforderungen](../requirements.md) · [Herkunft und Nutzungsrechte](../data/discovery.md) · [Projektstand](../../STATUS.md)
