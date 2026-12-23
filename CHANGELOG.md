# Changelog

## 26.0.5 (2026-12-23)

Doku
* Architektur-Briefing in `doc/architektur-briefing.md`: Zusammenfassung, Komponenten, Techniken im Detail und Verhalten bei Ausfällen. Im README verlinkt.

## 26.0.4 (2026-12-23)

Doku
* README: Liste der nötigen Hardware und Zugänge, Anleitung für den Raspberry Pi Zero 2 W von der leeren SD-Karte bis zu Home Assistant und Batteriespeicher.

## 26.0.3 (2026-12-23)

Geändert
* `doc/homeassistant-mqtt.yaml`: Leistung, Spannung, Strom und Leistungsfaktor werden nach 60 s ohne neue Werte in Home Assistant nicht verfügbar (`expire_after`), statt den letzten Wert weiter anzuzeigen.

## 26.0.2 (2026-12-23)

Neu
* RPi-Reporter als Option: `sudo bash setup.sh reporter` schickt CPU-Last, Temperatur, Speicher und SD-Belegung vom Pi an Home Assistant. Version 1.8.5, ohne pip, der MQTT-Zugang kommt aus `smartmeter.json`.
* Patch für den Reporter: Debian-Name aus `os-release`, keine Versionsabfrage beim Hersteller, ein Messfehler stoppt ihn nicht mehr, bei einem Ausfall werden seine Sensoren in Home Assistant nicht verfügbar.

Geändert
* `setup.sh BACKUP.tgz` installiert den Reporter nicht mehr automatisch mit.
* `setup.sh check`: frühere Neustarts sind nur noch ein Hinweis, kein Fehler.
* Journal im RAM auf 20 MB begrenzt.

Behoben
* `setup.sh`: eine nicht ausgefüllte Config-Vorlage blockiert das Backup nicht mehr.
* `doc/homeassistant-mqtt.yaml`: richtige Geräteklassen und Einheiten für Leistung, Spannung, Strom und Leistungsfaktor. Wer die alte Vorlage verwendet, sollte seine Config anpassen.

Doku
* README: fixer USB-Pfad unter `/dev/serial/by-id/` statt `/dev/ttyUSB0` empfohlen.

## 26.0.1 (2026-12-23)

Erste Version als eigenes Repo, für Raspberry Pi OS Lite mit Debian 13. Die Änderungen gelten gegenüber den alten Skripten unter Debian 11.

Neu
* `setup.sh` richtet alles ein, aktualisiert und prüft mit `check` die ganze Kette vom Zähler bis zum virtuellen Shelly.
* Unit-Tests, unter anderem mit dem Beispieltelegramm aus dem EVN-Folder.
* Architektur-Bild im README.

Geändert
* Alle Python-Pakete kommen aus Debian, pip und venv entfallen. Ein kleiner eigener Parser ersetzt `gurux-dlms`.
* Umstieg auf paho-mqtt 2.
* Beide Dienste laufen ohne root, die Configs liegen in `/etc/raspigrid`.
* Der virtuelle Shelly antwortet mit HTTP 503, wenn der letzte Wert älter als 30 s ist. Vorher hat er alte Werte weiter als gültig ausgegeben.
* smartmeter gilt erst als gestartet, wenn die ersten Werte verschickt sind.

Behoben
* Die Prüfsumme der Telegramme wird geprüft, gestörte Telegramme werden verworfen.
* Ein abgelehnter MQTT-Login steht im Log, statt unbemerkt zu bleiben.
* Der Leistungsfaktor am virtuellen Shelly war um den Faktor 100 zu klein.

Entfernt
* InfluxDB-Ausgabe, `printValue` und `baudrate` in der Config. Alte Configs funktionieren weiter, die Einträge werden ignoriert.
