#!/bin/bash
# Removes tailscale-killswitch-bypass and its ip rules.
set -uo pipefail

NAME=tailscale-killswitch-bypass

sudo systemctl disable --now "$NAME" 2>/dev/null
sudo "/usr/local/sbin/$NAME" clean 2>/dev/null
sudo rm -f "/usr/local/sbin/$NAME" "/etc/systemd/system/$NAME.service"
sudo systemctl daemon-reload

echo "Removed. Settings in /etc/default/$NAME were kept; delete that file if you don't need it."
