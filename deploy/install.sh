#!/usr/bin/env bash
# Run ON THE PI, from the project folder:  sudo bash deploy/install.sh [--kiosk] [--password <admin password>]
# Without --password the first install asks for one (Enter = random); later runs keep the existing one.
# Safe to run again after every upload: it only adds what is missing and restarts the service.
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo:  sudo bash deploy/install.sh"; exit 1; }

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_USER="${SUDO_USER:-}"
[ -n "$APP_USER" ] && [ "$APP_USER" != "root" ] || { echo "Run it with sudo from your normal user, not as root."; exit 1; }
APP_HOME="$(getent passwd "$APP_USER" | cut -d: -f6)"
case "$APP_DIR" in
  *" "*) echo "The folder path contains spaces ($APP_DIR). Move the project somewhere without spaces, e.g. ~/smart-parking, and run again."; exit 1 ;;
esac
sudo -u "$APP_USER" test -w "$APP_DIR" || { echo "$APP_USER cannot write to $APP_DIR. Unzip the project in your home folder and run again."; exit 1; }
KIOSK=0
ADMIN_PW=""
while [ $# -gt 0 ]; do
  case "$1" in
    --kiosk) KIOSK=1 ;;
    --password) [ $# -ge 2 ] || { echo "--password needs a value, e.g. --password MyPass123"; exit 1; }
                ADMIN_PW="$2"; shift ;;
    --password=*) ADMIN_PW="${1#--password=}" ;;
    *) echo "unknown option: $1  (use --kiosk, --password <new admin password>)"; exit 1 ;;
  esac
  shift
done
PORT=5000
ENV_FILE=/etc/smartparking.env

# Admin password rules: at least 8 characters (same as the admin panel), and no spaces, quotes, \ $ ` or #,
# so it survives the env file and ssh unchanged.
check_password() {
  [ "${#1}" -ge 8 ] || { echo "The admin password needs at least 8 characters."; return 1; }
  case "$1" in
    *[[:space:]\"\'\\\$\`#]*) echo "The admin password must not contain spaces, quotes, \\, \$, \` or #."; return 1 ;;
  esac
}

if [ -n "$ADMIN_PW" ]; then
  check_password "$ADMIN_PW" || exit 1
elif [ ! -f "$ENV_FILE" ] && [ -t 0 ]; then
  # First install, run by a person: ask now, before the long package install.
  while true; do
    read -rsp "Choose the admin password (at least 8 characters, Enter for a random one): " ADMIN_PW; echo
    [ -z "$ADMIN_PW" ] && break
    check_password "$ADMIN_PW" || continue
    read -rsp "Type it again: " PW2; echo
    [ "$ADMIN_PW" = "$PW2" ] && break
    echo "The two passwords differ, try again."
  done
fi

echo "==> Installing system packages"
apt-get update -qq
apt-get install -y python3-venv python3-pip python3-gpiozero python3-lgpio python3-spidev rsync
# mfrc522 needs the RPi.GPIO API: Pi 5 uses the rpi-lgpio shim, older Pis the classic package.
if ! python3 -c "import RPi.GPIO" 2>/dev/null; then
  apt-get install -y python3-rpi-lgpio || apt-get install -y python3-rpi.gpio
fi

echo "==> Enabling SPI (needed by the RFID reader)"
raspi-config nonint do_spi 0 || echo "   could not enable SPI automatically: run 'sudo raspi-config' > Interface Options > SPI"

echo "==> Giving $APP_USER access to GPIO and SPI"
usermod -aG gpio,spi "$APP_USER"

echo "==> Python environment"
# --system-site-packages: use the apt-provided gpiozero/lgpio/spidev that match this Pi model.
sudo -u "$APP_USER" python3 -m venv --system-site-packages "$APP_DIR/venv"
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --quiet -r "$APP_DIR/requirements-pi.txt"
# --no-deps: do not let pip replace the system RPi.GPIO / spidev with builds that do not fit this Pi.
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --quiet --no-deps mfrc522
sudo -u "$APP_USER" mkdir -p "$APP_DIR/data"


if [ ! -f "$ENV_FILE" ]; then
  if [ -n "$ADMIN_PW" ]; then
    echo "==> Creating $ENV_FILE with the admin password you chose"
  else
    echo "==> Creating $ENV_FILE with a random admin password"
    ADMIN_PW="$(openssl rand -base64 12 | tr -d '/+=')"
    echo "    Admin password: $ADMIN_PW   (write it down; change it with: sudo bash setup.sh --password <new>)"
  fi
  # Subshell: keep umask 077 for this secret file only, not for files created later (service, kiosk).
  (umask 077; cat > "$ENV_FILE" <<EOF
PARKING_ADMIN_PASSWORD=$ADMIN_PW
PARKING_ADMIN_PASSWORD_VERSION=$(date +%s)
PARKING_SECRET=$(openssl rand -hex 24)
PARKING_RESERVATION_S=180
EOF
  )
elif [ -n "$ADMIN_PW" ]; then
  echo "==> Setting the new admin password in $ENV_FILE"
  # A new version makes the app apply this password even if it equals the old one (resets a panel change).
  (umask 077; { grep -v '^PARKING_ADMIN_PASSWORD\(_VERSION\)\?=' "$ENV_FILE" || true
                echo "PARKING_ADMIN_PASSWORD=$ADMIN_PW"; echo "PARKING_ADMIN_PASSWORD_VERSION=$(date +%s)"; } > "$ENV_FILE.new")
  mv "$ENV_FILE.new" "$ENV_FILE"
else
  echo "==> Keeping the admin password in $ENV_FILE (to change it: sudo bash setup.sh --password <new>)"
fi

echo "==> Installing the systemd service"
sed -e "s|@APP_DIR@|$APP_DIR|g" -e "s|@APP_USER@|$APP_USER|g" \
  "$APP_DIR/deploy/smartparking.service" > /etc/systemd/system/smartparking.service
systemctl daemon-reload
systemctl enable smartparking.service >/dev/null
systemctl restart smartparking.service

if [ "$KIOSK" -eq 1 ]; then
  echo "==> Setting up the entrance screen (Chromium kiosk) for $APP_USER"
  bash "$APP_DIR/deploy/kiosk.sh" "$APP_USER" "$APP_HOME" "$PORT"
fi

sleep 2
echo
systemctl --no-pager --lines=5 status smartparking.service || true
IP="$(hostname -I | awk '{print $1}')"
echo
echo "Done. From any device on the network:"
echo "  Live map:        http://$IP:$PORT/"
echo "  Entrance screen: http://$IP:$PORT/entrance"
echo "  Admin panel:     http://$IP:$PORT/admin"
echo "Logs:   journalctl -u smartparking -f"
echo "If SPI or the gpio group were just enabled, reboot once:  sudo reboot"
