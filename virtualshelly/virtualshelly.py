"""Virtueller Shelly 3EM: gibt die Smartmeter-Werte aus MQTT als Shelly-HTTP-API weiter.

Aufruf: virtualshelly.py [config.json]
Ohne frische Werte kommt HTTP 503. Ein alter Messwert ist schlimmer als keiner,
weil der Batteriespeicher danach regelt.
"""
import json
import logging
import os
import random
import sys
import time

import paho.mqtt.client as mqtt
from flask import Flask, jsonify

MAX_AGE_SECONDS = 30  # der Zähler liefert alle 5 s
POWER = "Smartmeter/Wirkleistunggesamt"
TOPICS = [POWER, "Smartmeter/WirkenergieBezug", "Smartmeter/WirkenergieLieferung", "Smartmeter/Leistungsfaktor"]
TOPICS += [f"Smartmeter/{kind}L{phase}" for kind in ("Spannung", "Strom") for phase in (1, 2, 3)]

app = Flask(__name__)
start_time = time.monotonic()
readings = {}  # Topic: (Wert, Zeitpunkt)


def on_connect(client, userdata, flags, reason_code, properties):
    if reason_code.is_failure:
        print(f"MQTT-Broker lehnt ab: {reason_code}")
        return
    print("MQTT verbunden")
    client.subscribe([(topic, 0) for topic in TOPICS])


def on_disconnect(client, userdata, flags, reason_code, properties):
    print(f"MQTT getrennt: {reason_code}, neuer Versuch läuft automatisch")


def on_message(client, userdata, msg):
    if msg.retain:  # Alter unbekannt
        return
    try:
        readings[msg.topic] = (float(msg.payload), time.monotonic())
    except ValueError:
        print(f"Kein Zahlenwert auf {msg.topic}: {msg.payload!r}")


def value(topic, default=0.0):
    return readings.get(topic, (default, 0))[0]


def is_fresh():
    return POWER in readings and time.monotonic() - readings[POWER][1] <= MAX_AGE_SECONDS


@app.before_request
def refuse_stale_values():
    if not is_fresh():
        return jsonify({"is_valid": False, "msg": "keine aktuellen Zählerwerte"}), 503


def get_meter_data(index):
    # Der Zähler liefert die Leistung nur gesamt, daher je Phase ein Drittel.
    # total und total_returned sind der ganze Zählerstand in kWh, auf jeder Phase gleich.
    return {
        "power": round(value(POWER) / 3, 2),
        "total": round(value("Smartmeter/WirkenergieBezug"), 2),
        "total_returned": round(value("Smartmeter/WirkenergieLieferung"), 2),
        "voltage": round(value(f"Smartmeter/SpannungL{index + 1}", 230), 2),
        "current": round(value(f"Smartmeter/StromL{index + 1}"), 2),
        "is_valid": True,
        "id": index,
        "pf": round(value("Smartmeter/Leistungsfaktor", 1), 3),
    }


@app.route("/emeter/<int:index>")
def emeter(index):
    if index > 2:
        return jsonify({"is_valid": False, "msg": "Invalid meter ID"}), 404
    return jsonify({k: v for k, v in get_meter_data(index).items() if k not in ("id", "is_valid")})


@app.route("/status")
def status():
    return jsonify({
        "wifi_sta": {
            "connected": True,
            "ip": "192.168.25.99",
            "rssi": random.randint(-60, -40),
            "ssid": "VirtualShellyNet",
        },
        "cloud": {"enabled": False, "connected": False},
        "mqtt": {"connected": True},
        "time": time.strftime("%H:%M"),
        "uptime": int(time.monotonic() - start_time),
        "ram_free": random.randint(30000, 40000),
        "fs_free": 100000,
        "device": {
            "type": "SH3EM",
            "mac": "AA:BB:CC:DD:EE:FF",
            "model": "SHEM-3",
            "fw_id": "20240105-103323/v1.0.0@915b2257",
        },
        "emeters": [get_meter_data(i) for i in range(3)],
        "total_power": round(value(POWER), 2),
        "input": [{"state": 0, "id": 0}],
        "relay": [{"ison": False, "has_timer": False, "id": 0}],
    })


def connect_mqtt(config):
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if config.get("username"):
        client.username_pw_set(config["username"], config.get("password"))
    client.on_connect = on_connect
    client.on_disconnect = on_disconnect
    client.on_message = on_message
    client.reconnect_delay_set(1, 30)
    client.connect_async(config["broker_host"], int(config["broker_port"]))
    client.loop_start()
    return client


def main():
    default = os.path.join(os.path.dirname(os.path.realpath(__file__)), "config.json")
    with open(sys.argv[1] if len(sys.argv) > 1 else default, encoding="utf-8") as f:
        config = json.load(f)
    logging.getLogger("werkzeug").setLevel(logging.ERROR)  # nicht jede Abfrage ins Log
    connect_mqtt(config["mqtt"])
    app.run(host="0.0.0.0", port=int(config.get("http_port", 80)))


if __name__ == "__main__":
    main()
