# Elastic as an MCP server (Agent Builder)

Recipe to connect Claude Code to the Elastic project via MCP. Repeat all of it when you switch projects.

- `.mcp.json` registers the `elastic` server → `$KB/api/agent_builder/mcp` (HTTP). It exposes ~74 tools: `platform_core_execute_esql`, `platform_core_search`, `security_alerts`, `security_attack_discovery_search`, `security_alertzero_actions_list`, workflows, watchlists, streams…
Recipe (OAuth 2.1; also **when you switch projects**, repeat everything):

1. **OAuth client in the project's Kibana**: Agent Builder → Tools → Manage MCP → Manage MCP clients (OAuth) → Create. Any name (e.g. "<your name> - Claude"), redirect URI type **Local** with the default URLs (`http://localhost/callback`, `…/oauth/callback`, `http://127.0.0.1/…`). It is a public client (no secret). Kibana shows the **Client ID** and the **MCP server URL**: copy them as they are.
2. **`.env`**: add `ELASTIC_MCP_SERVER_URL` and `ELASTIC_MCP_CLIENTID`. If it is another project, also update `ELASTIC_API_KEY` and `KB`/`ES`/`FLEET_URL`.
3. **`scripts/07_setup_mcp.sh`** (idempotent): generates `.mcp.json` from `.env` (`elastic` server, `type: http`, `oauth.clientId`; the client id is not a secret and goes in literally because Claude Code does not read `.env`) and probes the endpoint (it must return 401 without credentials; 404 = wrong URL).
4. **Authorize** (once per project): open `claude` in this folder, approve the project server, `/mcp` → `elastic` → Authenticate (or `claude mcp login elastic`) → browser → log in to Elastic Cloud → **Authorize** (don't leave the page open for long: the callback expires). Check in Kibana: Manage MCP clients shows the connection counter going up.
5. Restart the Claude Code session: ~74 tools appear (`platform_core_execute_esql`, `security_alerts`, `security_attack_discovery_search`, `security_alertzero_actions_list`, workflows, watchlists, streams…).

Notes and errors seen:
- The connection acts with the **permissions of the user who authorizes** (they need access to the *project*, not just the org, and to Agent Builder) and expires after 30 days without use (repeat step 4).
- The URL must match the client's exactly (it ends in `/api/agent_builder/mcp`; in a non-default space it contains `/s/<space>/`), otherwise it fails with 400 `VALIDATION.OAUTH`. The old `/api/chat/mcp` returns 404.
- **`sso.forbidden`** (cloud.elastic.co/home?error_code=sso.forbidden…) when clicking Authorize: it was a Cloud session problem, not the OAuth client or the redirect URIs. It was solved by logging in with **Okta/SSO in a private window**, checking that the project opens from that session, and authorizing with a fresh link from that same window (links expire).
- The API key in `.env` is **not** a Cloud API key (it returns 401 on api.elastic-cloud.com): it only works for Kibana/ES (`kb`/`es`). The MCP also works with it (header `Authorization: ApiKey …`, privileges `feature_agentBuilder.read`, `feature_actions.read` and cluster `monitor_inference`) as plan B, but with broad permissions and no per-connection revocation.
- Serverless/UIAM: the Workers' service accounts are only created when a person turns the Workers on from the UI (Security → AlertZero). If Endpoint Analysis runs before that, it fails with `ServiceAccountExecutionError … token exchange (status 500)` (it happened on 2026-11-24 08:44-08:51 UTC, already resolved). In a new project, turn the Workers on in the UI **before** `05_enable_alertzero.sh`.
