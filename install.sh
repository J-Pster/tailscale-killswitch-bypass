#!/bin/bash
# Installs tailscale-killswitch-bypass as a systemd service.
set -euo pipefail
cd "$(dirname "$0")"

NAME=tailscale-killswitch-bypass

sudo install -m 755 "$NAME" "/usr/local/sbin/$NAME"
sudo install -m 644 "$NAME.service" "/etc/systemd/system/$NAME.service"
if [ ! -e "/etc/default/$NAME" ]; then
    sudo install -m 644 "$NAME.default" "/etc/default/$NAME"
fi
sudo systemctl daemon-reload
sudo systemctl enable --now "$NAME"

echo
echo "Installed. Current state:"
sleep 1
"/usr/local/sbin/$NAME" status
