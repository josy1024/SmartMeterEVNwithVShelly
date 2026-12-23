#!/usr/bin/env bash
# setup-raspigrid.sh
# Richtet raspigrid (Pi Zero 2 W) auf einer frischen SD-Karte ein.
# Voraussetzung: Raspberry Pi OS Lite 64 bit, Debian 13 (trixie), Benutzer josy.
#
#   sudo bash setup-raspigrid.sh /home/josy/raspigrid-setup.tgz   einrichten
#   sudo bash setup-raspigrid.sh check                            nur prüfen
#
# Kann man mehrmals laufen lassen. Auf der alten Karte (Debian 11) bricht es ab.

set -euo pipefail

SM_DIR=/home/josy/evn/SmartMeterEVNSagemcom-T210-D
VS_DIR=/home/josy/virtualshelly
RP_DIR=/opt/RPi-Reporter-MQTT2HA-Daemon
BASE=/opt/raspigrid
VENV=$BASE/venv
RP_VENV=$BASE/venv-reporter
SERVICES=(smartmeter virtualshelly)

say()  { printf '\n== %s\n' "$*"; }
die()  { printf 'ABBRUCH: %s\n' "$*" >&2; exit 1; }

check() {
  local bad=0 s
  say "Prüfung"
  for s in smartmeter virtualshelly rpi-reporter; do
    systemctl cat "$s" >/dev/null 2>&1 || { echo "--  $s ist nicht eingerichtet"; continue; }
    if systemctl is-active --quiet "$s"; then
      echo "ok  $s läuft (Neustarts: $(systemctl show -p NRestarts --value "$s"))"
    else
      echo "!!  $s läuft NICHT, siehe: journalctl -u $s -n 50"; bad=1
    fi
  done
  if [ -e /dev/ttyUSB0 ]; then echo "ok  /dev/ttyUSB0 ist da"
  else echo "!!  /dev/ttyUSB0 fehlt, steckt der Zähler-Adapter?"; bad=1; fi
  if grep -q ':80 ' <<<"$(ss -ltn)"; then echo "ok  Port 80 offen (virtueller Shelly)"
  else echo "!!  auf Port 80 hört niemand"; bad=1; fi
  free -m
  echo "Ob in Home Assistant frische Werte ankommen, musst du dort selbst anschauen."
  return $bad
}

[ "$(id -u)" -eq 0 ] || die "bitte mit sudo starten"
if [ "${1:-}" = check ]; then check; exit $?; fi

# --- Vorprüfung, bevor irgendwas geändert wird ---
BACKUP=${1:-}
[ -n "$BACKUP" ] || die "Pfad zum Backup fehlt: sudo bash $0 /home/josy/raspigrid-setup.tgz"
[ -f "$BACKUP" ] || die "Backup nicht gefunden: $BACKUP"
. /etc/os-release
[ "${VERSION_CODENAME:-}" = trixie ] || die "das ist ${PRETTY_NAME:-unbekannt}, nicht Debian 13. Falsche Karte?"
[ "$(dpkg --print-architecture)" = arm64 ] || die "das ist kein 64-bit-System"
id josy >/dev/null 2>&1 || die "Benutzer josy fehlt"

LIST=$(tar -tzf "$BACKUP")
for f in "${SM_DIR#/}/AusleseSkript.py" "${VS_DIR#/}/v_shelly3em_4.py" \
         etc/systemd/system/smartmeter.service etc/systemd/system/virtualshelly.service; do
  grep -qx "$f" <<<"$LIST" || die "im Backup fehlt $f"
done

say "System aktualisieren (dauert am Zero)"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y full-upgrade
apt-get -y install python3-venv unattended-upgrades

say "Skripte und Dienste aus dem Backup holen"
systemctl stop "${SERVICES[@]}" rpi-reporter 2>/dev/null || true
WANT=("${SM_DIR#/}" "${VS_DIR#/}" etc/systemd/system/smartmeter.service etc/systemd/system/virtualshelly.service)
HAS_RP=0
if grep -q "^${RP_DIR#/}/ISP-RPi-mqtt-daemon.py$" <<<"$LIST"; then HAS_RP=1; WANT+=("${RP_DIR#/}"); fi
tar -xzf "$BACKUP" -C / "${WANT[@]}"
chown -R josy:josy /home/josy/evn "$VS_DIR"

say "Python-Pakete für smartmeter und virtualshelly"
mkdir -p "$BASE"
cat > "$BASE/requirements.txt" <<'EOF'
# paho-mqtt: bewusst 1.6.1 wie bisher bei root, ab 2.0 geändertes API
paho-mqtt==1.6.1
gurux-dlms==1.0.143
# liefert pkg_resources für gurux-dlms, neuere setuptools haben es nicht mehr
setuptools<81
pyserial==3.5
sdnotify==0.3.2
pycryptodomex>=3.20,<4
beautifulsoup4>=4.12,<5
lxml>=5.3,<7
flask>=3,<4
EOF
[ -x "$VENV/bin/python" ] || python3 -m venv "$VENV"
"$VENV/bin/pip" install --no-cache-dir --only-binary=lxml,pycryptodomex -r "$BASE/requirements.txt"

"$VENV/bin/python" - <<'EOF' || die "Python-Import klappt nicht, Dienste werden nicht gestartet"
import serial, sdnotify, lxml
import paho.mqtt.client
from bs4 import BeautifulSoup
from Cryptodome.Cipher import AES
from flask import Flask, jsonify
from gurux_dlms.GXDLMSTranslator import GXDLMSTranslator
from gurux_dlms.TranslatorOutputType import TranslatorOutputType
print("Importe ok")
EOF

say "Dienste auf das venv umstellen"
# Original-Units bleiben wie sie waren, nur der Startbefehl wird überschrieben
dropin() {
  mkdir -p "/etc/systemd/system/$1.service.d"
  printf '[Service]\nExecStart=\nExecStart=%s\n' "$2" > "/etc/systemd/system/$1.service.d/venv.conf"
}
dropin smartmeter    "$VENV/bin/python $SM_DIR/AusleseSkript.py"
dropin virtualshelly "$VENV/bin/python v_shelly3em_4.py"

if [ "$HAS_RP" = 1 ] && [ -f "$RP_DIR/requirements.txt" ]; then
  say "RPi-Reporter"
  [ -x "$RP_VENV/bin/python" ] || python3 -m venv "$RP_VENV"
  if "$RP_VENV/bin/pip" install --no-cache-dir -r "$RP_DIR/requirements.txt" 'paho-mqtt<2'; then
    cat > /etc/systemd/system/rpi-reporter.service <<EOF
[Unit]
Description=RPi Reporter MQTT2HA
Wants=network-online.target
After=network-online.target

[Service]
User=daemon
SupplementaryGroups=video
WorkingDirectory=$RP_DIR
ExecStart=$RP_VENV/bin/python -u $RP_DIR/ISP-RPi-mqtt-daemon.py
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF
    SERVICES+=(rpi-reporter)
  else
    echo "Reporter-Pakete klappen nicht, der Reporter bleibt aus. Zähler und Shelly sind nicht betroffen."
  fi
else
  echo "RPi-Reporter nicht im Backup, wird ausgelassen."
fi

say "Updates automatisch, Logs begrenzen, Reboot am ersten Samstag im Monat um 10:00"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
cat > /etc/apt/apt.conf.d/52raspigrid <<'EOF'
Unattended-Upgrade::Origins-Pattern {
  "origin=Raspberry Pi Foundation,codename=${distro_codename}";
};
EOF
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=100M\n' > /etc/systemd/journald.conf.d/raspigrid.conf
cat > /etc/systemd/system/monats-reboot.service <<'EOF'
[Unit]
Description=Monatlicher Reboot

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl --no-block reboot
EOF
cat > /etc/systemd/system/monats-reboot.timer <<'EOF'
[Unit]
Description=Reboot am ersten Samstag im Monat

[Timer]
OnCalendar=Sat *-*-01..07 10:00:00
Persistent=false

[Install]
WantedBy=timers.target
EOF

say "Starten"
systemctl daemon-reload
systemctl restart systemd-journald
systemctl enable --now monats-reboot.timer
systemctl enable "${SERVICES[@]}"
systemctl restart "${SERVICES[@]}" || true
echo "90 Sekunden warten, damit der systemd-Watchdog (60 s) auch einmal dran war"
sleep 90
check || die "etwas passt noch nicht, siehe oben"
say "Fertig. Jetzt HA anschauen, dann einmal 'sudo reboot' und danach 'sudo bash $0 check'"
