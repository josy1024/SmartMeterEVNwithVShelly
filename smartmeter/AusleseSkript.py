"""Liest den EVN-Smartmeter (M-Bus, DLMS verschlüsselt) und schickt die Werte per MQTT.

Aufruf: AusleseSkript.py [config.json]
systemd: READY kommt nach den ersten verschickten Werten, WATCHDOG nach jedem
weiteren Telegramm. "läuft" heißt damit: es kommen wirklich Daten an.
"""
import json
import os
import sys
import time
from datetime import datetime, timezone

import paho.mqtt.client as mqtt
import sdnotify
import serial
from Cryptodome.Cipher import AES

TELEGRAM_BYTES = 282
# Der Zähler sendet alle 5 s rund 1,2 s lang. 2,5 s nach einem Fehlstart ist sicher Pause.
RESYNC_SECONDS = 2.5
NEEDED_CONFIG = ("port", "key", "mqttbrokerip", "mqttbrokerport", "mqttbrokeruser", "mqttbrokerpasswort")

# OBIS-Kennzahl: (Name, Faktor, Nachkommastellen)
OBIS = {
    "0100010800ff": ("WirkenergieBezug", 0.001, 3),
    "0100020800ff": ("WirkenergieLieferung", 0.001, 3),
    "0100010700ff": ("WirkleistungBezug", 1, 0),
    "0100020700ff": ("WirkleistungLieferung", 1, 0),
    "0100200700ff": ("SpannungL1", 0.1, 1),
    "0100340700ff": ("SpannungL2", 0.1, 1),
    "0100480700ff": ("SpannungL3", 0.1, 1),
    "01001f0700ff": ("StromL1", 0.01, 2),
    "0100330700ff": ("StromL2", 0.01, 2),
    "0100470700ff": ("StromL3", 0.01, 2),
    "01000d0700ff": ("Leistungsfaktor", 0.001, 3),
}
# DLMS-Datentyp: Länge in Bytes (uint32, uint16)
UINT_BYTES = {0x06: 4, 0x12: 2}


class TelegramError(Exception):
    """Telegramm unvollständig, gestört oder nicht entschlüsselbar."""


def load_config(path):
    with open(path, encoding="utf-8") as f:
        config = json.load(f)
    missing = [k for k in NEEDED_CONFIG if k not in config]
    if missing:
        raise SystemExit(f"In {path} fehlt: {', '.join(missing)}")
    return config


def decrypt(data, key):
    """Prüft das erste M-Bus-Telegramm und gibt die entschlüsselte APDU zurück."""
    if len(data) < 28 or data[0] != 0x68 or data[3] != 0x68 or data[1] != data[2]:
        raise TelegramError("kein M-Bus-Start")
    end = 4 + data[1]
    if len(data) < end + 2 or data[end + 1] != 0x16:
        raise TelegramError("Telegramm unvollständig")
    if sum(data[4:end]) & 0xFF != data[end]:
        raise TelegramError("Prüfsumme falsch")
    nonce = data[11:19] + data[22:26]  # System Title + Frame Counter
    apdu = AES.new(key, AES.MODE_GCM, nonce=nonce).decrypt(data[26:end])
    if apdu[:2] != b"\x0f\x80":
        raise TelegramError("Entschlüsselung ergibt keine Zählerdaten, stimmt der Schlüssel?")
    return apdu


def parse(apdu):
    """Holt die Messwerte aus der APDU. Fehlt einer, ist das ganze Telegramm ungültig."""
    values = {}
    for obis, (name, factor, digits) in OBIS.items():
        marker = b"\x09\x06" + bytes.fromhex(obis)
        pos = apdu.find(marker)
        pos += len(marker)
        size = UINT_BYTES.get(apdu[pos]) if pos >= len(marker) and pos < len(apdu) else None
        raw = apdu[pos + 1:pos + 1 + size] if size else b""
        if not size or len(raw) != size:
            raise TelegramError(f"{name} fehlt im Telegramm")
        number = int.from_bytes(raw, "big")
        values[name] = round(number * factor, digits) if digits else number
    values["Wirkleistunggesamt"] = values["WirkleistungBezug"] - values["WirkleistungLieferung"]
    return values


def on_connect(client, userdata, flags, reason_code, properties):
    if reason_code.is_failure:
        print(f"MQTT-Broker lehnt ab: {reason_code}")
    else:
        print("MQTT verbunden")


def on_disconnect(client, userdata, flags, reason_code, properties):
    print(f"MQTT getrennt: {reason_code}, neuer Versuch läuft automatisch")


def connect_mqtt(config):
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="SmartMeter")
    if config["mqttbrokeruser"]:
        client.username_pw_set(config["mqttbrokeruser"], config["mqttbrokerpasswort"])
    client.on_connect = on_connect
    client.on_disconnect = on_disconnect
    client.reconnect_delay_set(1, 30)
    client.connect_async(config["mqttbrokerip"], int(config["mqttbrokerport"]))
    client.loop_start()
    return client


def main():
    default = os.path.join(os.path.dirname(os.path.realpath(__file__)), "config.json")
    config = load_config(sys.argv[1] if len(sys.argv) > 1 else default)
    key = bytes.fromhex(config["key"])
    started = datetime.now(timezone.utc).isoformat()
    systemd = sdnotify.SystemdNotifier()
    client = connect_mqtt(config)
    ready = False

    # Ist der Adapter weg, fliegt hier eine Exception und systemd startet neu.
    with serial.Serial(config["port"], 2400, timeout=10) as port:
        while True:
            data = port.read(TELEGRAM_BYTES)
            try:
                if not data:
                    raise TelegramError("keine Daten vom Zähler")
                values = parse(decrypt(data, key))
            except TelegramError as err:
                print(f"Telegramm verworfen: {err}")
                time.sleep(RESYNC_SECONDS)
                port.reset_input_buffer()
                continue

            if not client.is_connected():
                print("Werte da, aber MQTT nicht verbunden: nicht verschickt")
                continue
            for name, value in values.items():
                client.publish(f"Smartmeter/{name}", value)
            client.publish("Smartmeter/last_seen", datetime.now(timezone.utc).isoformat())
            client.publish("Smartmeter/uptime", started)
            if not ready:
                print(f"Erste Werte verschickt: {values['Wirkleistunggesamt']} W")
                systemd.notify("READY=1")
                ready = True
            systemd.notify("WATCHDOG=1")


if __name__ == "__main__":
    main()
