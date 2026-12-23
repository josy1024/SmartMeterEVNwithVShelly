# SmartMeterEVNwithVShelly

Liest den EVN-Smartmeter (Netz NÖ, Sagemcom T210-D) über die Kundenschnittstelle aus, schickt die Werte per MQTT an Home Assistant und gibt sie als virtueller Shelly 3EM per HTTP weiter, zum Beispiel an einen Batteriespeicher.

Läuft auf einem Raspberry Pi Zero 2 W mit Raspberry Pi OS Lite, Debian 13 (trixie). Alle Python-Pakete für Zähler und Shelly kommen aus Debian, es gibt dafür kein pip und kein venv.

![Architektur: Zähler, Raspberry Pi, MQTT-Broker, Home Assistant und Batteriespeicher](doc/architektur.svg)

Wie das Ganze aufgebaut ist und warum, steht im [Architektur-Briefing](doc/architektur-briefing.md).

## Was du brauchst

Hardware
* Raspberry Pi Zero 2 W mit Netzteil (5 V, 2,5 A, Micro-USB)
* microSD-Karte, ab 8 GB
* USB-OTG-Adapter von Micro-USB auf USB-A, der Zero hat keine normale USB-Buchse
* M-Bus-Konverter auf USB (M-Bus Slave auf USB-Seriell), er muss am Pi als `/dev/ttyUSB0` auftauchen
* Kabel mit RJ12-Stecker (6P6C) zur Kundenschnittstelle P1 am Zähler, M-Bus liegt auf Pin 3 und 4: [Belegung](doc/RJ12-Pinout.PNG)

Zugänge und Dienste
* Schlüssel für die Kundenschnittstelle. Den gibt es bei Netz NÖ per Mail an smartmeter@netz-noe.at, mit Kundennummer oder Vertragskontonummer und Zählernummer. Er kommt mit der Post, also früh genug anfordern.
* MQTT-Broker mit Benutzer und Passwort, zum Beispiel Mosquitto in Home Assistant
* WLAN mit 2,4 GHz beim Zähler, 5 GHz kann der Zero 2 W nicht

## Raspberry Pi Zero 2 W aufsetzen

1. SD-Karte am PC mit dem [Raspberry Pi Imager](https://www.raspberrypi.com/software/) beschreiben:
   * Gerät: Raspberry Pi Zero 2 W
   * Betriebssystem: Raspberry Pi OS (other), dann Raspberry Pi OS Lite (64-bit). Nicht die Legacy-Version, die ist noch Debian 12.
   * In den Einstellungen Hostname, Benutzer mit Passwort, WLAN samt Land und Zeitzone eintragen und SSH einschalten. Ohne das kommst du ohne Bildschirm nicht auf den Pi.
2. Karte in den Pi stecken. Der M-Bus-Konverter kommt mit dem OTG-Adapter an die Buchse `USB`, das Netzteil an `PWR IN`.
3. Einschalten und ein paar Minuten warten, der erste Start dauert.
4. Vom PC aus einloggen, mit dem eigenen Benutzer und Hostnamen:

   ```bash
   ssh BENUTZER@HOSTNAME.local
   ```

   Klappt der Name nicht, die IP-Adresse aus dem Router nehmen.
5. Debian-Version und USB-Adapter prüfen:

   ```bash
   grep PRETTY_NAME /etc/os-release
   ls /dev/serial/by-id/
   ```

   Es muss Debian 13 (trixie) dastehen, und der zweite Befehl muss den Adapter zeigen.
6. Im Router dem Pi immer dieselbe IP-Adresse geben, damit der Batteriespeicher ihn findet.

## Einrichten

1. Repo holen und Setup starten:

   ```bash
   sudo apt update && sudo apt install -y git
   git clone https://github.com/josy1024/SmartMeterEVNwithVShelly.git
   cd SmartMeterEVNwithVShelly
   sudo bash setup.sh
   ```

   Beim ersten Mal aktualisiert es das System, legt zwei Config-Dateien an und endet mit `ABBRUCH: Zugangsdaten eintragen`. Das gehört so.
2. Schlüssel und MQTT-Zugang eintragen:

   ```bash
   sudo nano /etc/raspigrid/smartmeter.json
   sudo nano /etc/raspigrid/virtualshelly.json
   ```

   Bei `port` am besten den fixen Pfad des USB-Adapters eintragen, und zwar ganz: `/dev/serial/by-id/` plus den Namen von oben. `/dev/ttyUSB0` geht auch, kann nach einem Wackelkontakt aber `/dev/ttyUSB1` heißen.
3. Setup nochmal starten:

   ```bash
   sudo bash setup.sh
   ```

   Am Ende muss `ok  virtueller Shelly liefert frische Zählerwerte` und `Fertig` dastehen.
4. In Home Assistant die Sensoren aus [doc/homeassistant-mqtt.yaml](doc/homeassistant-mqtt.yaml) als `mqtt.yaml` übernehmen und in der `configuration.yaml` mit `mqtt: !include mqtt.yaml` einbinden.
5. Im Batteriespeicher einen Shelly 3EM mit der IP-Adresse vom Pi eintragen.

Mit einem Backup der alten Skripte geht es ohne Schritt 2: `sudo bash setup.sh BACKUP.tgz`.

Das Setup schaltet auch automatische Updates ein und startet den Pi am ersten Samstag im Monat um 10:00 neu.

## RPi-Reporter (optional)

```bash
sudo bash setup.sh reporter
```

Schickt CPU-Last, Temperatur, Speicher, SD-Belegung und offene Updates vom Pi per MQTT, Home Assistant legt die Sensoren selbst an. Es ist der [RPi-Reporter-MQTT2HA-Daemon](https://github.com/ironsheep/RPi-Reporter-MQTT2HA-Daemon) 1.8.5, ohne pip. Den MQTT-Zugang nimmt er aus `/etc/raspigrid/smartmeter.json`.

## Update

```bash
git pull && sudo bash setup.sh
```

Die Configs in `/etc/raspigrid` bleiben dabei unverändert.

## Prüfen

```bash
sudo bash setup.sh check
journalctl -u smartmeter -u virtualshelly -f
```

* smartmeter gilt erst als gestartet, wenn die ersten Werte verschickt sind. Gehen 60 s keine Werte raus, weil der Zähler nichts liefert oder der MQTT-Broker weg ist, startet systemd den Dienst neu.
* Der virtuelle Shelly antwortet mit HTTP 503, wenn der letzte Wert älter als 30 s ist.
* Das Log liegt bei Raspberry Pi OS nur im RAM und ist nach einem Reboot weg.

## Tests

```bash
python3 -m unittest discover tests
```

## Änderungen

Siehe [CHANGELOG.md](CHANGELOG.md).

## Herkunft

Auslesen des Zählers nach [SmartMeterEVNSagemcom-T210-D](https://github.com/josy1024/SmartMeterEVNSagemcom-T210-D), ursprünglich von greenMike, [Anleitung von Michael Reitbauer](https://www.michaelreitbauer.at/smart-meter-monitoring/). Lizenz: GPL-3.0, siehe LICENSE.
