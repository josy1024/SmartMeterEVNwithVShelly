# Architektur-Briefing SmartMeterEVNwithVShelly

Stand: v26.0.4, Dezember 2026

## Zusammenfassung

Ein Raspberry Pi Zero 2 W liest alle 5 Sekunden den EVN-Smartmeter aus, entschlüsselt die Werte und schickt sie per MQTT an Home Assistant. Ein zweiter Dienst gibt dieselben Werte als virtueller Shelly 3EM per HTTP weiter, damit ein Batteriespeicher nach dem Netzbezug regeln kann.

* Zwei kleine Python-Dienste, dazwischen nur der MQTT-Broker. Sie starten und laufen unabhängig voneinander.
* Lieber kein Wert als ein alter: Ohne frische Messwerte antwortet der virtuelle Shelly mit einem Fehler.
* "Läuft" heißt, dass Daten fließen: systemd meldet den Zähler-Dienst erst nach den ersten verschickten Werten als gestartet und startet ihn neu, wenn 60 Sekunden nichts rausgeht.
* Alle Python-Pakete für die zwei Dienste kommen aus Debian, ohne pip und venv. Systemupdates laufen automatisch.
* Wichtigste Grenze: Der MQTT-Broker ist für beide Wege nötig. Ist er weg, bekommen Home Assistant und der Speicher keine Werte.

![Architektur](architektur.svg)

## Der Weg eines Messwerts

1. Der Zähler schickt ein verschlüsseltes Telegramm über die Kundenschnittstelle P1.
2. Der M-Bus-Konverter macht daraus eine serielle Schnittstelle am USB.
3. `smartmeter` prüft das Telegramm, entschlüsselt es und holt die Messwerte heraus.
4. Er schickt jeden Wert als eigenes MQTT-Topic unter `Smartmeter/` an den Broker.
5. Home Assistant liest die Topics als Sensoren.
6. `virtualshelly` liest dieselben Topics und beantwortet damit die HTTP-Abfragen vom Batteriespeicher.

## Komponenten

| Komponente | Aufgabe | Technik |
|---|---|---|
| EVN-Smartmeter (Sagemcom T210-D) | misst und sendet alle 5 s | M-Bus über RJ12, 2400 Baud, DLMS/COSEM, AES |
| M-Bus-Konverter | bringt den M-Bus auf USB | USB-Seriell, am Pi `/dev/ttyUSB0` oder fixer Pfad unter `/dev/serial/by-id/` |
| Raspberry Pi Zero 2 W | führt die Dienste aus | Raspberry Pi OS Lite, Debian 13 (trixie) |
| `smartmeter` | Zähler lesen, Werte verschicken | Python, pyserial, PyCryptodome, paho-mqtt, sdnotify |
| MQTT-Broker | verteilt die Werte | MQTT, Port 1883, zum Beispiel Mosquitto in Home Assistant |
| Home Assistant | Sensoren, Verlauf, Energie | MQTT-Sensoren aus `homeassistant-mqtt.yaml` |
| `virtualshelly` | spielt einen Shelly 3EM | Python, Flask, paho-mqtt, HTTP auf Port 80 |
| Batteriespeicher | regelt nach dem Netzbezug | fragt die Shelly-HTTP-API ab |
| `rpi-reporter` (optional) | Zustand vom Pi an Home Assistant | RPi-Reporter-MQTT2HA-Daemon 1.8.5, MQTT Discovery |
| `setup.sh` | einrichten, aktualisieren, prüfen | Bash, apt, systemd |

## Techniken im Detail

### Zähler lesen und entschlüsseln

* Ein Telegramm hat 282 Bytes. Der Dienst prüft Startzeichen, Länge, Endzeichen und Prüfsumme, bevor er entschlüsselt.
* Verschlüsselt ist mit AES-GCM und dem Schlüssel vom Netzbetreiber. Die Nonce besteht aus dem System Title des Zählers und dem Frame Counter im Telegramm.
* Der GCM-Prüfwert (Tag) wird nicht kontrolliert. Ob die Entschlüsselung geklappt hat, zeigt der Anfang der Daten (`0f 80`).
* Statt einer DLMS-Bibliothek gibt es einen kleinen eigenen Parser. Er sucht 11 feste OBIS-Kennzahlen. Fehlt eine, wird das ganze Telegramm verworfen, halbe Datensätze gibt es also nicht.
* Nach einem kaputten Telegramm wartet der Dienst 2,5 s und leert den Puffer. Damit steigt er in der Sendepause wieder sauber ein.

### MQTT

* Je Messwert ein Topic, dazu `last_seen` (letztes Telegramm) und `uptime` (Start des Dienstes), beide in UTC.
* Die Werte gehen mit QoS 0 und ohne Retain raus. Nach 5 s kommt ohnehin der nächste, und so bleibt kein alter Wert am Broker liegen.
* Bricht die Verbindung ab, verbinden sich beide Dienste selbst neu, mit 1 bis 30 s Abstand. Werte aus der Zwischenzeit werden verworfen und nicht nachgeschickt.
* In Home Assistant sorgt `expire_after: 60` dafür, dass alte Werte für Leistung, Spannung, Strom und Leistungsfaktor nicht stehen bleiben. Die Zählerstände behalten ihren letzten Wert.

### Virtueller Shelly

* Endpunkte: `/status` und `/emeter/0` bis `/emeter/2`.
* Ist der letzte Leistungswert älter als 30 s, kommt HTTP 503. Retained-Nachrichten werden ignoriert, weil ihr Alter unbekannt ist.
* Der Zähler liefert die Leistung nur gesamt. Jede Phase bekommt ein Drittel, die Summe stimmt also, die einzelnen Phasen nicht.
* Spannung und Strom sind echte Werte je Phase. Der Zählerstand ist auf allen drei Phasen der gleiche Gesamtwert, man darf ihn also nicht zusammenzählen.
* Geräteangaben wie WLAN, MAC und Firmware sind Platzhalter.

### Ausfallsicherheit mit systemd

| Mechanismus | Wirkung |
|---|---|
| `Type=notify` | `smartmeter` gilt erst nach den ersten verschickten Werten als gestartet |
| `TimeoutStartSec=90` | kommt beim Start nichts, neuer Versuch |
| `WatchdogSec=60` | gehen 60 s keine Werte raus, Neustart |
| `Restart=always`, `StartLimitIntervalSec=0` | es wird immer weiter probiert, nie aufgegeben |
| `monats-reboot.timer` | Neustart vom Pi am ersten Samstag im Monat um 10:00, aktiviert neue Kernel |

### Sicherheit

* Beide Dienste laufen als eigener Systembenutzer `raspigrid` ohne Login, mit `NoNewPrivileges`, `ProtectSystem=strict` und `ProtectHome`.
* `virtualshelly` darf Port 80 nutzen (`CAP_NET_BIND_SERVICE`), ohne root zu sein. `smartmeter` kommt über die Gruppe `dialout` an den USB-Adapter.
* Zählerschlüssel und MQTT-Zugang liegen nur in `/etc/raspigrid` (Rechte 640) und nicht im Repo.
* MQTT und die Shelly-API laufen unverschlüsselt, die Shelly-API auch ohne Anmeldung. Das ist fürs Heimnetz gedacht, nicht fürs Internet.

### Betrieb und Updates

* `unattended-upgrades` installiert täglich Updates von Debian und Raspberry Pi.
* Eigene Skripte kommen nur mit `git pull && sudo bash setup.sh`. Ausgefüllte Configs bleiben dabei unverändert.
* Das Log liegt im RAM (höchstens 20 MB). Das schont die SD-Karte, nach einem Reboot ist es aber weg.
* `sudo bash setup.sh check` prüft die ganze Kette: Die Abfrage am Shelly gelingt nur, wenn Zähler, MQTT und Shelly zusammen laufen.
* Der RPi-Reporter ist auf einen festen Stand von 1.8.5 gesetzt und bekommt einen kleinen Patch für Debian 13.

## Was passiert, wenn etwas ausfällt

| Ausfall | Folge | Erholung |
|---|---|---|
| Zähler oder Kabel liefert nichts | nach 30 s HTTP 503, nach 60 s sind Leistung, Spannung und Strom in Home Assistant nicht verfügbar, der Zählerstand bleibt stehen | von selbst, sobald Telegramme kommen |
| USB-Adapter weg | `smartmeter` beendet sich, sonst wie oben | neuer Versuch alle 20 s |
| MQTT-Broker weg, auch beim Neustart des Brokers | keine Werte für Home Assistant und Speicher | Verbindung kommt von selbst wieder |
| Home Assistant startet neu, der Broker läuft weiter | Speicher bekommt weiter Werte | nichts nötig |
| Pi ohne Strom | keine Werte, Shelly nicht erreichbar | Dienste starten beim Hochfahren |
| Falscher Zählerschlüssel | Telegramme werden verworfen, Hinweis im Log | Schlüssel in der Config ausbessern |

## Entscheidungen und warum

* Zwei Dienste statt einem: Der Shelly kann neu starten, ohne dass das Auslesen stockt.
* Eigener Parser statt DLMS-Bibliothek: weniger Abhängigkeiten, und am Zero 2 W mit 512 MB RAM zählt jedes Paket.
* Nur Debian-Pakete: Sicherheitsupdates kommen automatisch mit, ein eigenes venv müsste jemand pflegen.
* HTTP 503 statt letztem Wert: Der Speicher regelt nach dem Wert, ein eingefrorener wäre schlimmer als keiner.

## Offen und nicht geprüft

* Wie der Batteriespeicher auf HTTP 503 reagiert, ist noch nicht getestet.
* Andere Zählertypen sind nicht getestet. Die Telegrammlänge ist fix auf 282 Bytes eingestellt.
