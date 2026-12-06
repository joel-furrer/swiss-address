# Glossar für SwissAddress

| Begriff | Bedeutung im Projekt |
| --- | --- |
| Edition | Fachlicher Datenstand einer Lieferung. Im Kopf stehen Gültigkeitsdatum und Editionscode. Die HTTP-Schnittstelle verwendet den Archivhash als Versionskennung. |
| PLZ / ONRP | Die PLZ ist der sichtbare vierstellige Code. ONRP identifiziert die postalische Ortschaft und unterscheidet auch Ortschaften mit identischer PLZ. |
| BFSNR / STRID / HAUSKEY | Quellschlüssel für politische Gemeinde, offizielle Strasse bzw. benannten Ort und Gebäude bzw. Eingang. Die Bedeutung gilt innerhalb einer Edition. |
| Alias | Alternative Bezeichnung. Je nach Quelltyp und Regel eignet sie sich für die Suche oder auch für die exakte postalische Validierung. |
| Windows-1252 / UTF-8 | Zeichencodierungen. Die angelieferte Datei verwendet Windows-1252. Nach kontrollierter Decodierung verwenden die Staging-Dateien UTF-8. |
| CRLF | Zwei Bytes (Wagenrücklauf und Zeilenvorschub) trennen die beobachteten Quellzeilen. |
| CRC / SHA-256 | CRC prüft den ZIP-Inhalt auf Beschädigung. Die SHA-256-Werte identifizieren die vollständigen Archiv- und Mitgliedsbytes. |
| Ownership / Borrowing | Ein Rust-Wert gehört einem Besitzer. Ein anderer Programmteil darf ihn über eine Referenz zeitweise verwenden. Der Reader leiht Felder des aktuellen Datensatzes aus. |
| Option / Result | Rust-Typen für vorhanden/fehlend und erfolgreich/fehlgeschlagen. Der Reader braucht beide, um eine gelesene Zeile, Dateiende und Fehler zu unterscheiden. |
| Staging / DEL | Privater Zwischenstand eines Imports und das für Db2 erzeugte Textladeformat. Die Quellkennung entscheidet über die Zieltabelle. |
| Importversuch | Datenbankvorgang mit eigener ATTEMPT_ID und Zustand. Mehrere Versuche dürfen sich auf dieselbe Archivdatei beziehen. |
| Primärschlüssel / referenzielle Integrität | Ein Schlüssel identifiziert eine Zeile. Eine Beziehung ist intakt, wenn z. B. die referenzierte Strasse in derselben Edition vorhanden ist. |
| Publikationszeiger | Eine kontrolliert geänderte Referenz bestimmt die aktuell lesbare Edition. Historische freigegebene Editionen behalten ihren Hash. |
| Transaktion / Commit / Rollback | Eine Gruppe von Änderungen wird gemeinsam bestätigt oder zurückgenommen. Der Import hat mehrere Teilcommits und eine eigene Freigabetransaktion. |
| Idempotenz / Recovery | Derselbe erfolgreiche Auftrag liefert beim Wiederholen dieselbe publizierte Version. Recovery klärt nach einem Unterbruch den wirklichen Zustand eines Versuchs. |
| ODBC / DSN | ODBC ist die Zugriffsschnittstelle für Datenbanken. Der Data Source Name verweist auf die Zielverbindung zum isolierten Db2-Projekt. |
| Gebundener Parameter | Ein Wert für ein Fragezeichen in einer SQL-Anweisung. Eingaben gelangen als Daten an den Treiber. |
| Index / RUNSTATS | Ein Index bietet einen geordneten Zugriffspfad. RUNSTATS aktualisiert die Verteilungs- und Grösseninformationen, die Db2 zur Planwahl verwendet. |
| Autocomplete / Debouncing | Vorschläge zu einer Eingabe und das kurze Abwarten beim Tippen vor der nächsten Anfrage. Nach der Auswahl wird die ID weitergereicht. |
| Nix Flake / Lockfile | Beschreibung der Build- und Entwicklungsumgebung und Festlegung konkreter Abhängigkeiten. Auch Cargo führt Lockfiles. |
| CI / Quality Gate | Automatisch ausgeführte Projektprüfungen und das Kriterium für ihr Bestehen. Ob die Zusammenführung technisch blockiert wird, regelt der Branchschutz. |
| Coverage | Anteil ausgeführter an gemappten Codezeilen für eine konkrete Testsuite. Die Berichte zählen Produktivcode und Inline-Testcode getrennt. |
