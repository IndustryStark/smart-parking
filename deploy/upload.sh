#!/usr/bin/env bash
# Run on your LAPTOP. Copies the project to the Raspberry Pi (and optionally installs it).
#
#   ./deploy/upload.sh pi@raspberrypi.local              # copy only
#   ./deploy/upload.sh pi@raspberrypi.local --install    # copy, then run the installer on the Pi
#   ./deploy/upload.sh pi@raspberrypi.local --install --kiosk   # also start the entrance screen on boot
#   ./deploy/upload.sh pi@raspberrypi.local --install --password MyPass123   # set / reset the admin password
set -euo pipefail

TARGET="${1:-}"
[ -n "$TARGET" ] || { echo "usage: $0 user@pi-address [--install] [--kiosk] [--password <admin password>]"; exit 1; }
shift
INSTALL=0; OPTS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --install) INSTALL=1 ;;
    --kiosk) OPTS="$OPTS --kiosk" ;;
    --password) [ $# -ge 2 ] || { echo "--password needs a value"; exit 1; }
                OPTS="$OPTS --password=$(printf %q "$2")"; shift ;;
    --password=*) OPTS="$OPTS --password=$(printf %q "${1#--password=}")" ;;
    *) echo "unknown option: $1"; exit 1 ;;
  esac
  shift
done

SRC="$(cd "$(dirname "$0")/.." && pwd)"
DEST="smartparking"   # relative to the Pi user's home

# data/ (the database) and venv/ are excluded, so re-uploading never wipes your chips and employees.
rsync -az --delete \
  --exclude 'venv/' --exclude 'data/' --exclude '__pycache__/' --exclude '.pytest_cache/' \
  --exclude '.git/' --exclude '.claude/' --exclude '*.db' \
  "$SRC/" "$TARGET:$DEST/"
echo "Uploaded to $TARGET:~/$DEST"

if [ "$INSTALL" -eq 1 ]; then
  # -t so sudo can ask for the Pi password
  ssh -t "$TARGET" "cd $DEST && sudo bash deploy/install.sh$OPTS"
else
  echo "Next, on the Pi:  cd $DEST && sudo bash deploy/install.sh [--kiosk] [--password <admin password>]"
fi
