#!/usr/bin/env bash
# Richtet Smartmeter und virtuellen Shelly auf dem Pi ein.
# Voraussetzung: Raspberry Pi OS Lite, Debian 13 (trixie).
#
#   sudo bash setup.sh BACKUP.tgz   erste Einrichtung, Zugangsdaten aus dem Backup
#   sudo bash setup.sh              Update, oder erste Einrichtung ohne Backup
#   sudo bash setup.sh reporter     dazu den RPi-Reporter (CPU, Temperatur, Speicher) einrichten
#   sudo bash setup.sh check        nur prüfen
#
# Kann man mehrmals laufen lassen. Vorhandene Configs in /etc/raspigrid bleiben, wie sie sind.

set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
APP=/opt/raspigrid
CONF=/etc/raspigrid
SVC_USER=raspigrid
RP_DIR=/opt/RPi-Reporter-MQTT2HA-Daemon
RP_URL=https://github.com/ironsheep/RPi-Reporter-MQTT2HA-Daemon.git
RP_REV=4951bc918c4d889467c3386794d9e0730add4ed6  # 1.8.5, main (1.9.x) ist laut Autor nicht fertig
RP_UNIT=/etc/systemd/system/rpi-reporter.service
OLD_SM=home/josy/evn/SmartMeterEVNSagemcom-T210-D/config.json
OLD_VS=home/josy/virtualshelly/config.json

say() { printf '\n== %s\n' "$*"; }
die() { printf 'ABBRUCH: %s\n' "$*" >&2; exit 1; }

check() {
  local bad=0 s n
  say "Prüfung"
  for s in smartmeter virtualshelly; do
    n=$(systemctl show -p NRestarts --value "$s" 2>/dev/null || echo 0)
    if ! systemctl is-active --quiet "$s"; then
      echo "!!  $s läuft NICHT, siehe: journalctl -u $s -n 50"; bad=1
    elif [ "${n:-0}" -gt 0 ]; then
      echo "--  $s läuft, wurde seit dem Start ${n}x neu gestartet, siehe: journalctl -u $s"
    else
      echo "ok  $s läuft"
    fi
  done
  # 200 gibt es nur, wenn die ganze Kette steht: Zähler, MQTT, Shelly
  if curl -fsS -m 5 -o /dev/null http://127.0.0.1/status; then
    echo "ok  virtueller Shelly liefert frische Zählerwerte"
  else
    echo "!!  virtueller Shelly liefert keine frischen Werte"; bad=1
  fi
  if systemctl cat rpi-reporter >/dev/null 2>&1; then
    if systemctl is-active --quiet rpi-reporter; then echo "ok  rpi-reporter läuft"
    else echo "--  rpi-reporter läuft nicht, für Zähler und Shelly egal"; fi
  fi
  return $bad
}

# Config aus dem Backup holen, aber nie eine ausgefüllte überschreiben
# $1 Ziel, $2 Pfad im Backup, $3 Vorlage
install_config() {
  if [ -f "$1" ] && ! cmp -s "$1" "$3"; then echo "$1 ist schon da, bleibt"; return; fi
  if [ -n "$BACKUP" ]; then
    tar -xzOf "$BACKUP" "$2" > "$TMP/config"
    install -m 640 -o root -g "$SVC_USER" "$TMP/config" "$1"
    echo "$1 aus dem Backup übernommen"
  else
    install -m 640 -o root -g "$SVC_USER" "$3" "$1"
    NEED_EDIT+=("$1")
  fi
}

# MQTT-Zugang kommt aus smartmeter.json, damit er nur an einer Stelle gepflegt wird
write_reporter_env() {
  python3 - "$CONF/smartmeter.json" <<'EOF'
import json, re, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
for name, key in (("HOSTNAME", "mqttbrokerip"), ("PORT", "mqttbrokerport"),
                  ("USERNAME", "mqttbrokeruser"), ("PASSWORD", "mqttbrokerpasswort")):
    value = re.sub(r'(["\\`$])', r"\\\1", str(c[key]))
    print(f'MQTT_{name}="{value}"')
EOF
}

# "|| return 1" überall, weil set -e hier nicht greift, wenn der Aufrufer mit || abfängt
install_reporter() {
  say "RPi-Reporter"
  apt-get -y install git net-tools python3-paho-mqtt python3-sdnotify python3-unidecode \
    python3-colorama python3-tzlocal python3-requests python3-apt || return 1
  [ -d "$RP_DIR" ] || git clone "$RP_URL" "$RP_DIR" || return 1
  git -C "$RP_DIR" cat-file -e "$RP_REV" 2>/dev/null || git -C "$RP_DIR" fetch origin || return 1
  git -C "$RP_DIR" checkout -q -f "$RP_REV" || return 1
  git -C "$RP_DIR" apply "$SRC/reporter/debian13.patch" || return 1
  install -d -m 755 /etc/raspigrid-reporter || return 1
  install -m 644 "$SRC/reporter/config.ini" /etc/raspigrid-reporter/config.ini || return 1
  (umask 077; write_reporter_env > "$CONF/reporter.env") || return 1
  install -m 644 "$SRC/systemd/rpi-reporter.service" "$RP_UNIT" || return 1
  systemctl daemon-reload
  systemctl enable rpi-reporter || return 1
  echo "Starten, der erste Blick auf die Paketliste dauert am Zero"
  systemctl restart rpi-reporter
}

[ "$(id -u)" -eq 0 ] || die "bitte mit sudo starten"
if [ "${1:-}" = check ]; then
  if check; then exit 0; else exit 1; fi
fi

# --- Vorprüfung, bevor irgendwas geändert wird ---
BACKUP=${1:-}
. /etc/os-release
[ "${VERSION_CODENAME:-}" = trixie ] || die "das ist ${PRETTY_NAME:-unbekannt}, nicht Debian 13"
export DEBIAN_FRONTEND=noninteractive
if [ "$BACKUP" = reporter ]; then
  [ -f "$CONF/smartmeter.json" ] || die "zuerst Zähler und Shelly einrichten: sudo bash $0"
  apt-get update
  install_reporter || die "Reporter startet nicht, siehe: journalctl -u rpi-reporter -n 50"
  say "Reporter läuft, Home Assistant legt die Sensoren selbst an"
  exit 0
fi
if [ -n "$BACKUP" ]; then
  [ -f "$BACKUP" ] || die "Backup nicht gefunden: $BACKUP"
  LIST=$(tar -tzf "$BACKUP")
  for f in "$OLD_SM" "$OLD_VS"; do
    grep -qxF "$f" <<<"$LIST" || die "im Backup fehlt $f"
  done
fi
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

say "Pakete (dauert am Zero)"
apt-get update
apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
apt-get -y install python3-serial python3-paho-mqtt python3-sdnotify \
  python3-pycryptodome python3-flask curl unattended-upgrades

say "Skripte, Configs und Dienste"
id "$SVC_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$SVC_USER"
install -d -m 755 "$APP"
install -d -m 750 -o root -g "$SVC_USER" "$CONF"
NEED_EDIT=()
install_config "$CONF/smartmeter.json" "$OLD_SM" "$SRC/smartmeter/config.example.json"
install_config "$CONF/virtualshelly.json" "$OLD_VS" "$SRC/virtualshelly/config.example.json"
install -m 644 "$SRC/smartmeter/AusleseSkript.py" "$SRC/virtualshelly/virtualshelly.py" "$APP/"
for s in smartmeter virtualshelly; do
  install -m 644 "$SRC/systemd/$s.service" /etc/systemd/system/
  # Drop-in vom alten Setup-Skript, würde sonst den alten Startbefehl erzwingen
  rm -f "/etc/systemd/system/$s.service.d/venv.conf"
done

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
# Raspberry Pi OS hält das Journal nur im RAM (Runtime), das schont die SD-Karte
printf '[Journal]\nSystemMaxUse=100M\nRuntimeMaxUse=20M\n' > /etc/systemd/journald.conf.d/raspigrid.conf
install -m 644 "$SRC/systemd/monats-reboot.service" "$SRC/systemd/monats-reboot.timer" /etc/systemd/system/
systemctl daemon-reload
systemctl restart systemd-journald
systemctl enable --now monats-reboot.timer

if [ "${#NEED_EDIT[@]}" -gt 0 ]; then
  die "Zugangsdaten eintragen in ${NEED_EDIT[*]}, dann nochmal: sudo bash $0"
fi

say "Starten (smartmeter wartet auf das erste Telegramm)"
systemctl enable smartmeter virtualshelly
systemctl restart virtualshelly || true
systemctl restart smartmeter || true
if [ -f "$RP_UNIT" ]; then
  install_reporter || echo "Reporter startet nicht, für Zähler und Shelly egal"
fi
echo "70 Sekunden warten, damit der Watchdog (60 s) auch einmal dran war"
sleep 70
check || die "etwas passt noch nicht, siehe oben"
say "Fertig. Jetzt Home Assistant und Zendure anschauen."
