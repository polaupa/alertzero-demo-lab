#!/usr/bin/env bash
# Demo CONTROL PANEL in the browser (http://127.0.0.1:8765): prepare/end the demo, pre-flight check,
# campaigns, live scenarios, Workers and FP noise with one click, with a live console and the lab state.
# It only listens on localhost and only runs the actions on its list (scripts/panel/server.py). Logs in logs/panel/.
# Usage: ./panel.sh            (Ctrl+C to close it; if you close it, running actions are stopped)
#      PANEL_PORT=9000 ./panel.sh
cd "$(dirname "$0")"
PORT=${PANEL_PORT:-8765}
if curl -s -o /dev/null "http://127.0.0.1:$PORT/api/config"; then echo "The panel is already open at http://127.0.0.1:$PORT"; open "http://127.0.0.1:$PORT"; exit 0; fi
( sleep 1.5; open "http://127.0.0.1:$PORT" ) &
exec python3 panel/server.py
