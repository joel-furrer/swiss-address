# Übungen und Kurzkarte

Die Übungen funktionieren mit Lesezugriff. Für die ersten beiden im kanonischen Checkout arbeiten, für die dritte am Arbeitsplatz im privaten Netz.

1. **Eine geliehene Zeile verfolgen.** In `src/lib.rs` die Signatur von `next_record` suchen, dann in `src/domain.rs` `Building<'a>` öffnen. Welche Angaben sind eigene Zahlen, welche verweisen auf Text im Puffer? Zwei aufeinanderfolgende Lesevorgänge skizzieren. Erwartung: Eine geliehene Bezeichnung aus der ersten Zeile kann nicht über die nächste veränderliche Ausleihe des Readers hinweg benutzt werden. Eine kopierte numerische Kennung dagegen schon.
2. **Den Fehler vor der Publikation finden.** `nix develop -c cargo test --locked -p swiss-address-import rejects_missing_duplicate_or_mismatched_counts` ausführen. In `bulk.rs` die vier Ladezähler und die Behandlung von Warnungen zeigen. Dann `finish_load` öffnen und die Stelle markieren, die bei diesem Fehler gar nicht erreicht wird: `writer.publish(id)`.
3. **Auswahl und fachliche Prüfung vergleichen.** Die direkte NixOS-Demo öffnen. Ein Beispiel mit `python3 -B docs/presentation/demo.py --base-url http://192.168.56.109:8786` bestimmen. Im Netzwerkprotokoll die Eltern-IDs und den Editionshash bis zur Hausauswahl verfolgen. Danach die geprüfte fehlende Hausbezeichnung verwenden. Erwartung: Die ID-Auswahl bestätigt einen konkreten Eingang, die Textprüfung liefert für die fehlende Bezeichnung `none`.
4. **Störung auf Papier durchspielen.** Der Writer wird nach einem bestätigten Ladepaket beendet. In `recover` den Zustandsentscheid suchen. Zeichnen, welche Zeilen im Kandidaten verbleiben können und wohin der Publikationszeiger noch zeigt. Danach erklären, weshalb ein Restore und eine Rückschaltung zu einer behaltenen Edition unterschiedliche Arbeiten sind.

## Kurzkarte für den Vortrag

| Minute | Zeigen | Satz, der sitzen muss |
| --- | --- | --- |
| 0–4 | Kopfdatum und Quellprofil | PLZ, Ortschaft und Eingang haben eigene Bedeutungen. Der Hash bezeichnet die genauen Archivbytes. |
| 4–8 | Crate-Graph, Reader, DEL-Dateien | Der Reader leiht Text aus. Der Writer lädt in einen eigenen Versuch. |
| 8–12 | Browser und `edition` | Erst Ort, dann Strasse, dann Eingang. Die Edition begleitet jede Auswahl. |
| 12–15 | Fehlversuch und Publikationszeiger | Bestätigte Ladepakete sind noch keine Freigabe. Db2 prüft Beziehungen und Vorgänger beim Umschalten. |
| 15–18 | Flake, unabhängiger Gast, CI | Der Lockfile fixiert Software. Eine eigene POSTDATA und geprüfte Backups ermöglichen unabhängigen Betrieb. |

**Ersatz bei Ausfall:** Bei einem Gastfehler die zweite Installation verwenden. Ohne Live-Verbindung den dokumentierten Abbruchfall und die SQL-Prüfung aus [demo.md](demo.md) zeigen und als früheren Nachweis kennzeichnen.
