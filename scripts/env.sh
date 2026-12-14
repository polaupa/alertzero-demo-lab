# source this: sets KB/ES endpoints and curl helpers using the API key in ../.env
_D="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
[ -f "$_D/.env" ] || { echo "Missing $_D/.env: cp .env.example .env and fill it in" >&2; return 1 2>/dev/null || exit 1; }
set -a; . "$_D/.env"; set +a
# Serverless Security project endpoints: they live in ../.env (template: ../.env.example), one per person.
# ELASTIC_API_KEY is an Elasticsearch/Kibana key of the project (NOT a Cloud API key: api.elastic-cloud.com returns 401).
# If you switch projects: update KB/ES/FLEET_URL, the key and ELASTIC_MCP_* in .env, and run 07_setup_mcp.sh.
: "${ELASTIC_API_KEY:?ELASTIC_API_KEY is missing in .env (copy .env.example)}"
: "${KB:?KB (Kibana URL) is missing in .env}"; : "${ES:?ES (Elasticsearch URL) is missing in .env}"; : "${FLEET_URL:?FLEET_URL is missing in .env}"
export KB="${KB%/}" ES="${ES%/}" FLEET_URL
kb() { local m=$1 p=$2; shift 2; curl -s -X "$m" -H "Authorization: ApiKey $ELASTIC_API_KEY" -H "kbn-xsrf: true" -H "x-elastic-internal-origin: kibana" -H "elastic-api-version: ${KBV:-2023-10-31}" -H "Content-Type: application/json" "$KB$p" "$@"; }
es() { local m=$1 p=$2; shift 2; curl -s -X "$m" -H "Authorization: ApiKey $ELASTIC_API_KEY" -H "Content-Type: application/json" "$ES$p" "$@"; }
