# Live-Demo mit lesendem Zugriff

**Ziel in vier Minuten:** Einen echten Eingang auswählen, dieselbe Zuordnung in IBM Db2 zeigen und einen fehlenden Eingang von einem technischen Fehler unterscheiden. Das Hilfsprogramm liest die veröffentlichte Edition, wählt einen vorhandenen eindeutigen Eingang und prüft auch die fehlende Hausbezeichnung. Es braucht nur Python 3 mit Standardbibliothek. Es erzeugt keine Datenbankobjekte und veröffentlicht keine Edition. Die lokalen Ausgaben mit Adressen bleiben im Vorführraum.

## Direkt auf der unabhängigen NixOS-VM

Vom Arbeitsplatz im Host-only-Netz zuerst die Datenbank und die Edition prüfen. Im Browser <http://192.168.56.109:8786/> öffnen. Der native Axum-Dienst liefert das Formular und alle API-Antworten. Db2 bleibt auf dem Gast über Loopback erreichbar.

```bash
url=http://192.168.56.109:8786
curl --noproxy '*' -fsS "$url/api/v1/ready"
curl --noproxy '*' -fsS "$url/api/v1/edition"
python3 -B docs/presentation/demo.py --base-url "$url" --check
python3 -B docs/presentation/demo.py --base-url "$url"
```

Die Bereitschaft muss POSTDATA und zweimal `true` ergeben. Am Abschlussdatum 14.12.2026 war die Ausgabe vom 17.10.2026 mit 4’094’306 Zeilen aktiv. Nach einer späteren Freigabe die angezeigte Edition und ein frisch ermitteltes Beispiel verwenden. Fällt der NixOS-Gast aus, ist Rocky ein unabhängiger Ersatz mit eigener Datenbank.

## Rocky mit SSH-Tunnel

Am Projektarbeitsplatz vom vollständigen Checkout aus arbeiten. Für die Rocky-Variante bleibt das erste Terminal für den SSH-Tunnel offen. Die Befehle verwenden die vorhandenen projektspezifischen SSH-Aliasse und die bekannte Hostidentität.

```bash
ssh -F "$HOME/.ssh/config" -o StrictHostKeyChecking=yes -o ForwardAgent=no \
    -o ExitOnForwardFailure=yes -N -L 127.0.0.1:8786:127.0.0.1:8786 swiss-address-vm
```

Im zweiten Terminal die Bereitschaft abfragen, das Beispiel vorbereiten und die Startseite im Browser öffnen. Bei bereits laufendem Projekttunnel genügt das zweite Terminal.

```bash
curl -fsS http://127.0.0.1:8786/api/v1/ready
python3 -B docs/presentation/demo.py --check
python3 -B docs/presentation/demo.py
```

Erwartet: Die Bereitschaft enthält `"published":true`. Die Demo gibt Gültigkeitsdatum, Hash, Ort, Strasse, sichtbare Hausbezeichnung sowie drei überprüfte IDs aus. Sie wählt über die echten GET-Routen anhand der aktuellen Edition und prüft im selben Datenstand sowohl eine ID-Auswahl als auch exakten Text. Bei Fehler oder unerwarteter Edition bricht sie ab. Für den ganzen Vortrag die gleiche veröffentlichte Version verwenden. [Oberfläche öffnen](http://127.0.0.1:8786/)

## Im Browser

1. Unter **Postcode or locality** die angezeigte PLZ eingeben. Bei mehreren Orten die Zeile mit dem ermittelten Ort und der passenden Identität wählen. Eine vollständige PLZ mit genau einer passenden Ortschaft kann automatisch übernommen werden. Am Vorschlag ist erkennbar, welche postalische Ortschaft gemeint ist.
2. Bei **Street** mit dem Namen aus der Ausgabe beginnen und die passende Strasse mit Maus oder Pfeil abwärts und Enter wählen. **Search directory** kann die bisherige Auswahl bereits als begrenzte Liste anzeigen.
3. Die ermittelte Angabe unter **House number** eingeben und den Eingang aus der Vorschlagsliste wählen. In **Address preview** die Zusammensetzung zeigen. **Validate address** liefert den zur Auswahl passenden Eingang. Die Gebäudekennung mit der Terminal-Ausgabe vergleichen.
4. Jetzt **nur das Hausfeld** ändern und die zuvor geprüfte fehlende Bezeichnung eingeben. Es entsteht keine bestätigte Auswahl. Die darunterliegende fachliche Textprüfung hat für diese Kombination `none` ergeben. Ein Ausfall der Verbindung würde dagegen eine Fehlerrückmeldung auslösen.
5. Mit **Reset** oder neuem Ort zeigen, dass die abhängigen Auswahlen zurückgesetzt werden. Mit Escape die offene Liste schliessen, ohne einen Eintrag zu übernehmen. Vor der SQL-Vorführung den ersten Fund nochmals aufrufen.

**Falls eine Nachfrage zur Ortssuche kommt:** Nach Reset zunächst `80`, dann `840`, dann `8406` eintippen. Die geprüfte Ausgabe lieferte 12 angezeigte Ergebnisse mit weiteren Treffern, dann acht Ergebnisse, dann genau einen automatisch übernommenen Ort. `8135` lieferte dagegen drei wählbare Ortsidentitäten. `Winterthur` und die Fehleingabe `Wintertur` lieferten je sechs passende Ortseinträge. Eine automatische Auswahl wäre hier fachlich falsch. Die Zahlen beziehen sich auf die Ausgabe vom 17.10.2026.

## Denselben Eingang direkt in Db2 nachweisen

Am Arbeitsplatz erzeugt `--sql` genau eine SELECT-Abfrage. Darin stehen die geprüften numerischen Schlüssel und der Hash der Edition. Sie verbindet die Lesesichten H01, H04 und H06 über **Versuchs-ID und Elternschlüssel**. Das erste Kommando zeigt die SQL-Anweisung zum Erklären. Das zweite führt sie auf Rocky als `chaddrr` aus. Das Wechseln zur Leseidentität benötigt den autorisierten Administratoralias. Die Abfrage selbst benötigt nur SELECT.

```bash
set -o pipefail
python3 -B docs/presentation/demo.py --sql
python3 -B docs/presentation/demo.py --sql | \
  ssh -F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no \
    swiss-address-vm-admin "sudo -n -Hu chaddrr bash -c 'set -ea; source /etc/swiss-address/runtime.env; export PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin; db2 connect to CHADDR >/dev/null; db2 -st; db2 connect reset >/dev/null'"
```

Erwartet: **eine** Zeile mit Datum, ONRP, STRID, HAUSKEY, ursprünglicher Quellzeilennummer und derselben Adresse. So führt die Spur bis zur physischen Gebäudezeile in der Eingabedatei. Der Hash grenzt die Edition ein. Bei einer anderen Edition könnte sich die gleiche numerische ID auf andere Quellwerte beziehen. Für eine spätere Ausgabe den Hilfsablauf frisch ausführen.

## Import, Recovery und CI zeigen

Für die Vorführung genügt ein lesender Nachweis. Unter CHADDRT liest der folgende Befehl als Writer seine vorhandenen Versuchsbelege. Er führt weder Import noch Recovery aus. Versuch 362 enthält die vollständige Veröffentlichung, 363 den geprüften Unterbruch und 421 das zurückgewiesene Gebäude ohne Strasse.

```bash
ssh -F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no \
  swiss-address-vm-admin "sudo -n -Hu chaddrw bash -se" <<'NACHWEIS'
set -a
source /etc/swiss-address/runtime.env
export PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin
db2 connect to CHADDRT
db2 "SELECT attempt_id,state,expected_rows FROM chaddr.attempt WHERE attempt_id IN (362,363,421) ORDER BY attempt_id"
db2 "SELECT edition_id FROM chaddr.publication WHERE slot=1"
db2 connect reset
NACHWEIS
```

Die Ausgabe zeigt `PUBLISHED`, `FAILED`, `FAILED`. In der gemessenen Installation blieb die Vollausgabe als 362 ausgewählt. Ergänzend den [Abbruchtest](../../ingest/test_interruption.py) öffnen: Nach dem ersten bestätigten Teilpaket stoppt er nur den eigenen Testprozess und kontrolliert den Publikationszeiger. Dieser schreibende Test gehört nicht zur Unterrichtsdemo.

In Forgejo den [absichtlich fehlgeschlagenen Lauf](http://localhost:3000/joel/swiss-address/actions/runs/10) und den [korrigierten Lauf](http://localhost:3000/joel/swiss-address/actions/runs/14) nebeneinander zeigen. Beide betreffen den dokumentierten Test-PR. Für den jetzt vorgeführten Stand den verlinkten Release- und Branchstatus aus [STATUS.md](../../STATUS.md) verwenden. Der [Abnahmebericht](../acceptance.md) unterscheidet lokale Rust-Tests, echte Db2-Prüfungen, Browser und Coverage.

## Falls ein Teil ausfällt

- **Nur der Browser ausgefallen:** `python3 -B docs/presentation/demo.py --check` und die SQL-Abfrage zeigen. Das prüft Live-API und Db2, die grafische Interaktion bleibt in diesem Durchlauf offen.
- **SSH-Verbindung oder Dienst ausgefallen:** Die Meldung zeigen und als Betriebsfehler bezeichnen. Als visuellen Ersatz den [geprüften Eingang der synthetischen Testedition](../images/directory-validation.png) zeigen. Offline im [Profil](../data/edition-20261017.md) Typ 06 und die Schlüsseltests öffnen, im [Abnahmebericht](../acceptance.md) die zwei gemessenen Vollimporte und den Unterbruch nachweisen. Den Datenweg am [synthetischen Beispiel](../../research/discovery/fixtures/sorting.utf8) erklären. Hier sind die Daten erfunden.
- **Nur die Db2-Leseidentität via SSH nicht verfügbar:** Den echten API-Treffer und die ausgegebene SQL-Abfrage zeigen. Die aktuelle direkte Db2-Vorführung in diesem Fall als nicht ausgeführt bezeichnen.
