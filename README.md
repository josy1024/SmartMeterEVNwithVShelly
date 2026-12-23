# SmartMeterEVNwithVShelly

Liest den EVN-Smartmeter (Netz NÖ, Sagemcom T210-D) über die Kundenschnittstelle aus, schickt die Werte per MQTT an Home Assistant und gibt sie als virtueller Shelly 3EM per HTTP weiter, zum Beispiel an einen Batteriespeicher.

Läuft auf einem Raspberry Pi Zero 2 W mit Raspberry Pi OS Lite, Debian 13 (trixie). Alle Python-Pakete für Zähler und Shelly kommen aus Debian, es gibt dafür kein pip und kein venv.

![Architektur: Zähler, Raspberry Pi, MQTT-Broker, Home Assistant und Batteriespeicher](doc/architektur.svg)

## Einrichten

```bash
sudo apt install git
git clone https://github.com/josy1024/SmartMeterEVNwithVShelly.git
cd SmartMeterEVNwithVShelly
sudo bash setup.sh
```

Beim ersten Mal legt das Skript `/etc/raspigrid/smartmeter.json` und `/etc/raspigrid/virtualshelly.json` an und bricht ab. Schlüssel vom Netzbetreiber und MQTT-Zugang eintragen, Skript nochmal starten. Mit einem Backup vom alten Pi geht es in einem Schritt: `sudo bash setup.sh BACKUP.tgz`.

Als `port` am besten den fixen Pfad des USB-Adapters eintragen. `/dev/ttyUSB0` kann nach einem Wackelkontakt `/dev/ttyUSB1` heißen.

```bash
ls /dev/serial/by-id/
```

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
