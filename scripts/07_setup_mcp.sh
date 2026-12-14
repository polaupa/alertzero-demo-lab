#!/usr/bin/env bash
# Configures the "elastic" MCP server (Elastic Agent Builder, OAuth 2.1) for Claude Code: generates ../.mcp.json from ../.env.
# Idempotent. Requires in .env: ELASTIC_MCP_SERVER_URL and ELASTIC_MCP_CLIENTID, which come from creating an OAuth client in the
# project's Kibana (Agent Builder -> Tools -> Manage MCP -> Manage MCP clients (OAuth) -> Create; default Local redirect URIs).
# If you switch projects: new OAuth client -> update those 2 variables and KB/ES/FLEET_URL in .env -> ./07_setup_mcp.sh
# Then you must authorize in the browser (once per project): see docs/MCP_SETUP.md.
set -euo pipefail
. "$(dirname "$0")/env.sh"
D="$(cd "$(dirname "$0")/.." && pwd)"
: "${ELASTIC_MCP_SERVER_URL:?missing ELASTIC_MCP_SERVER_URL in .env}"; : "${ELASTIC_MCP_CLIENTID:?missing ELASTIC_MCP_CLIENTID in .env}"
case "$ELASTIC_MCP_SERVER_URL" in */api/agent_builder/mcp) ;; *) echo "Unexpected URL: it must end in /api/agent_builder/mcp (copy it as is from Kibana)"; exit 1;; esac
[ "${ELASTIC_MCP_SERVER_URL%/api/agent_builder/mcp}" = "$KB" ] || echo "WARNING: the MCP URL does not match KB in .env (a /s/<id>/ space or a different project?)"
jq -n --arg url "$ELASTIC_MCP_SERVER_URL" --arg cid "$ELASTIC_MCP_CLIENTID" \
  '{mcpServers:{elastic:{type:"http",url:$url,oauth:{clientId:$cid}}}}' > "$D/.mcp.json"
echo ".mcp.json written (server 'elastic', client id ${ELASTIC_MCP_CLIENTID:0:4}…)"
# Probe WITHOUT credentials: a live endpoint requires authentication (401/403). 404 = wrong URL; 000 = no network.
echo "endpoint probe: HTTP $(curl -s -m 20 -o /dev/null -w '%{http_code}' -X POST "$ELASTIC_MCP_SERVER_URL" -H 'Content-Type: application/json' -H 'kbn-xsrf: true' -d '{}')"
echo "Next: start 'claude' in this folder, approve the server and /mcp -> elastic -> Authenticate (or: claude mcp login elastic)."
