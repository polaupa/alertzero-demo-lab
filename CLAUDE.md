# AlertZero demo lab — read this first

Demo environment for **Elastic Security AlertZero** (agentic SOC, Serverless Security project; previously a 9.6 snapshot stateful cluster), built on **multipass** VMs on the presenter's Mac (arm64 or Intel; the agent arch follows `uname -m`).
Real Elastic Agent + Elastic Defend telemetry, attacks are **harmless simulations**, and AlertZero turns the alerts into proposals.
For the presenter's view (story, talk track, checklist) see `docs/DEMO_GUIDE.md`. This file covers how the lab works and how to change it.
**Do not read every script to get oriented.** This file plus the header comment of each script should be enough.

This repo is shared by an Elastic SA team; each person runs their own Serverless project and VMs. The team is international: everything in the repo (docs, comments, script output, logs, commit messages) is written in **English**. Chat replies go in the user's own language.

## Map

```
.env                      ELASTIC_API_KEY + KB/ES/FLEET_URL of YOUR project (secret, git-ignored: never print it or copy it into other files)
.env.example              Template for .env (committed)
docs/MCP_SETUP.md         Elastic MCP server recipe (OAuth), only when switching projects
docs/*.pptx               Intro slides (`(EN)` = English, the other one is Spanish)
README.md                 Runbook: how to run the demo from zero (demo_start → checks → demo_stop)
docs/DEMO_SCRIPT.md       Customer talk track: acts, what to say and click, objections, plan B, IOC cheat sheet
docs/DEMO_GUIDE.md        Presenter guide: story, talk track, checklist, changing clusters
scripts/env.sh            Loads ../.env (fails if KB/ES/FLEET_URL/key missing) + helpers  kb METHOD /path  /  es METHOD /path   (source it)
scripts/demo_start.sh [--keep]    ENTRY POINT: VMs → agents → reset (98) → config (05) → noise + attacks (fast) → Triage → Discovery/Tuning/Hunt/Coverage once → waits for proposals → stops noise cron (~25-35 min)
scripts/panel.sh                  WEB CONTROL PANEL (http://127.0.0.1:8765): every action below with one click, live console, lab state, alerts per scenario. UI in English, Elastic style, customer-safe; Presenter mode = visible switch top-right or key P (talking points from scenarios.json `notes`, Lab operations grouped before/during/after/maintenance with what/when/duration/impact, link to the technical guide /guide = panel/guide.html, presenter-facing, English). Restart panel.sh after editing server.py (HTML is re-read per request). Code: scripts/panel/server.py (closed action list, localhost only) + panel/index.html + panel/guide.html
scripts/demo_check.sh             Pre-flight GO / NO-GO per act of the talk track (read only)
scripts/09_scenarios.sh list|run <id>|clean <id>|clean-all   Short on-demand scenarios (1 per alert family), metadata + validated rules in scripts/scenarios.json
scripts/demo_stop.sh              Stop the FP noise + stop the VMs (AlertZero state is kept) + today's LLM tokens
scripts/llm_usage.sh [days]       LLM tokens per day and top workflows (from .workflows-step-executions usage.totalTokens)
scripts/wf_cost.sh [days|--brief]   Workflow executions per day + estimated ECU (what the serverless bill charges) + which Workers are still enabled
scripts/98_reset_alertzero.sh [--yes]  Cancel in-flight workflows + delete alerts, attack discoveries, proposals, investigations, fingerprints, impact
scripts/00_refresh_demo_data.sh   Alias of demo_start.sh --keep
scripts/01_provision_vms.sh       VMs (2 GB each, attacker 1 GB, + 2 GB swap; VM_MEM/VM_CPUS/ATTACKER_MEM) + provisioning + Fleet policy + agent install. `hosts` arg = only rewrite /etc/hosts with current IPs (demo_start calls it); `source` arg = functions only
scripts/fleet_integrations.py     Package policies (Defend in DETECT mode, system, osquery, auditd)
scripts/01b_detection_rules.sh    Install prebuilt rules + enable Linux rules (Defend/System, no ML) + Defend promotion
scripts/02_attack_npm_supplychain.sh  Campaign A (dev-ws01 → ci-build01), drives the RAT through tasks on the C2
scripts/03_attack_linux_ransomware.sh Campaign B (web-prod01 → db-prod01), driven over SSH from ext-host
scripts/08_attack_cicd_cryptominer.sh Campaign C: Jenkins RCE on ci-build01 → stolen CI/CD deploy key pushes the same nodeupd implant (campaign A's RAT) over SSH to dev-ws01, web-prod01, db-prod01 → disguised cryptominer (xmrig-named python3 copy running payloads/www/minerstub.py) + defense evasion + C2 beacon on all 4 hosts at once. One fleet-wide story for Attack Discovery to group.
scripts/04_fp_noise.sh start|burst N|stop   FP noise "acme-cfgmgmt" (cron every 5 min on the 4 hosts)
scripts/05_enable_alertzero.sh    Service accounts + Workers + required settings (idempotent)
scripts/06_run_workers_now.sh [triage discovery tuning coverage hunt|all]   Run Workers on demand
scripts/07_setup_mcp.sh           Genera .mcp.json (servidor MCP "elastic", OAuth) desde .env; receta en docs/MCP_SETUP.md
scripts/99_restore_victims.sh     Clean up artifacts + release isolated hosts
scripts/status.sh                 Proposals by category, closed, investigations, latest workflow executions
scripts/alerts_summary.sh [min]   Alerts by rule and host
scripts/lib_c2.sh                 Deploy/start the fake C2 on ext-host (systemd-run units az-c2, az-listener)
scripts/payloads/                 c2server.py, www/ (s.sh stage2, nodeupd.py RAT, lock.py ransomware), npm-pkg/
scripts/.work/                    Agent tarball 9.5.7 (370 MB) and provisioning logs, all disposable
logs/                             Output of the attack runs (logs/panel/: one log per panel job; logs/scenarios/)
```

## Lab

| VM | hostname | Role | Agent |
|---|---|---|---|
| az-dev-ws01 | dev-ws01 | developer `mgarcia` (node/npm) | Defend |
| az-ci-build01 | ci-build01 | CI, `jenkins` (NOPASSWD sudo) | Defend |
| az-web-prod01 | web-prod01 | nginx, `deploy`/`Summer2026!`, sudoers `find` (GTFOBins) | Defend |
| az-db-prod01 | db-prod01 | postgres, `dbadmin` (NOPASSWD sudo), `/srv/backups` | Defend |
| az-attacker | ext-host | C2 :8080 (`/p/` payloads, `/t/<host>` tasks, `/r/` results, `PUT /u/` exfil), nc :4444 | — |

- **IPs are dynamic** (multipass DHCP, different on every Mac, always 192.168.x). Scripts must use the hostnames above, never IPs; they resolve through the `# alertzero-hosts-begin` block in each VM's `/etc/hosts`, rewritten by `01_provision_vms.sh hosts`.

- Fleet policy `AlertZero Demo - Linux Servers` (looked up by name; id changes per cluster). Agent **9.5.7 GA** linux-arm64/x86_64 (highest offered by serverless Fleet; override with `AGENT_VERSION`).
- The 9.6.0-SNAPSHOT Endpoint fails against serverless ES (calls APIs that return 410). The snapshot download source is only used when `AGENT_VERSION=*SNAPSHOT`.
- The RAT (`~/.cache/.node-gyp/nodeupd`, a copy of python3) polls `/t/<hostname>` and runs each new task (`#id:` changes) through `/bin/sh`.
- To add an attack phase to campaign A, use `task <host> '<script>'` in 02. Each phase is separated with `nap <s>` (`fast` = 20 s).

## AlertZero: how it is configured (internal 9.6 APIs, discovered by trial and error)

Internal routes need the header `elastic-api-version: 1`. Use `KBV=1 kb ...`. **Unset KBV** for public `/api/...` routes, because those take `2023-10-31`.

- **Workers**
  - `GET /internal/alertzero/workers`
  - `PATCH /internal/alertzero/workers/{id}` with body `{"enabled":true,"settingsRevision":<current or null>,"settings":{"serviceAccountId":"kibana/alertzero_<x>","autonomy":"manual|assisted|supervised","scheduleInterval":"15m"}}`.
  - Without `settingsRevision`, the PATCH fails with "without its revision".
  - Without a service account, it fails with "enabled without a service account".
- **Service accounts**:
  - Stateful: `POST /internal/security/service_account {"name":"alertzero_<x>","roles":["alertzero_<x>"]}`, and serviceAccountId = `kibana/alertzero_<x>`. The roles are built in: alert_triage, attack_discovery, endpoint_analysis, rule_coverage, rule_tuning, threat_hunt.
  - **Serverless (UIAM)**: creating them with any API key fails ("Provided credential is not compatible with UIAM"). They are created only when a real user turns the Workers on in the UI (Security → AlertZero), with roles `_alertzero_<x>`.
  - **On serverless, never PATCH Workers via API (enable, autonomy, serviceAccountId). The user does it in the UI.**
    - On 2026-11-24, workers PATCHed with invented ids (`kibana/alertzero_x`) made UIAM's `credentials/_exchange` return 5xx, and the IAM team got paged.
    - PATCHes made with the API key also left the scheduled tasks failing with `AUTHENTICATION.API_KEY Authentication failed`. Manual runs (`POST /api/workflows/.../run`) still worked.
    - Fix: turn each Worker off and on again in the UI.
    - On serverless, 05 only reads Worker state and applies settings.
- **Required settings** (all applied by 05):
  - `contextEngine:enabled=true`, otherwise the Forensics handoff fails.
  - `workflows:ui:showManagedWorkflows=true`.
  - Alert analysis workflow via `PUT /internal/security_solution/alert_analysis_workflow/settings`. Without `workflowEnabled:true`, Alert Triage fails with "requires Alert Analysis". Connector: `Anthropic-Claude-Sonnet-4-6` (EIS).
- **Running on demand**: `POST /api/workflows/workflow/<id>/run {"inputs":{}}`.
  - Worker workflow ids: `system-security-floor-alert-triage-default`, `...-floor-attack-discovery-default`, `...-detection-rule-tuning-default`, `...-detection-rule-coverage-default`, `...-hunt-continuous-threat-hunt-default`.
  - Status: `GET /api/workflows/workflow/<id>/executions?size=1`.
- **Proposals**: `GET /internal/alertzero/proposals/category/{respond|configure|investigate}` and `/proposals/closed`.
- **Where AlertZero state lives** (this is what 98 deletes):
  - `.kibana-proposals-*`: proposals
  - `ai-index-idx-security-investigations`: investigations
  - `ai-index-idx-security-attack-fingerprints`: attack dedup. If it isn't cleared, new attacks count as duplicates.
  - `.kibana-investigation-impact-*`
  - `.internal[.adhoc].alerts-security.attack.discovery.alerts-default-*`
  - `.alerts-security.alerts-default`
  - Cancel in-flight runs: `POST /api/workflows/workflow/<id>/executions/cancel`.
- **Triage verdicts**: tags on the alert (`kibana.alert.workflow_tags`): `az:true_positive|false_positive|inconclusive|triage_pending`.
- **Debugging failures**: index `.workflows-executions` (field `error.message`), and `.workflows-step-executions` for each step.
- **Threat intel**: 66 reports in `.kibana-threat-reports` (ingested by workflows when Hunt is turned on). Hunt runs every 4 h, so use `06_run_workers_now.sh hunt coverage`.
- **Model tiers**:
  - Set in Stack Management → Feature Settings → AlertZero (UI only). They default to the first available EIS model.
  - On `alert-zero` that default was `.openai-gpt-6-sol`, and AD produced 0 attacks with it, so set Claude.
  - Read the current setting with `KBV=1 kb GET /internal/search_inference_endpoints/settings` (feature `alertzero_frontier`, …).
  - `GET /api/attack_discovery/generations` shows the `connector_id` used and `alerts_context_count`.
- **AD only sees the 100 newest open alerts**, so FP noise must be closed by Triage first. Expect 2-3 discovery runs.
- **Autonomy in the demo**:
  - Triage and Attack Discovery: supervised.
  - Endpoint Analysis: **manual**, so the isolations stay pending as the human-on-the-loop moment.
  - Tuning and Coverage: assisted.
  - Hunt: manual.

- **Where the LLM credits go** (measured 2026-12-02 with `llm_usage.sh`, 9 days, ~32M tokens):
  - Rule Coverage (`coverage-review` + `rule-creation`) ≈ 65 %, Rule Tuning review ≈ 13 %, Endpoint Analysis ≈ 8 %, alert analysis (Triage) ≈ 6 %, Attack Discovery ≈ 8 %.
  - Coverage on its 1h schedule re-reviews every hour while there are new alerts (6-8M tokens/day on days the VMs stayed up with FP noise). With the VMs stopped, the scheduled Workers use ~0 tokens.
  - So: demo_start runs Coverage only once and never re-runs it; it stops the noise cron when done; demo_stop stops the VMs. Recommended in the UI: Coverage and Tuning schedule 24h.
  - Endpoint Analysis runs every minute (~1,440 runs/day) but only does ES searches: no tokens.
- **Serverless bill (checked 2026-12-07): the cost is `Workflow Execution` (0.0131 ECU per execution), not LLM tokens.** EIS LLM tokens are not on the bill; Jina embeddings cost ~0.36 ECU.
  - With the VMs stopped the project still runs ~1,800 executions/day ≈ 24 ECU/day. Endpoint Analysis (fixed 1m, no schedule setting) is ~1,440 of them (~80 %). The rest come from Triage 15m, the AD/Tuning/Coverage worker triplets 1h, threat-intel 1h, Hunt 4h (+ `hunt-find-or-create-investigation`, which always fails).
  - Days with UI activity add children (`ai.conversation.updated` → investigation-summary): 2026-12-02 had 3,729.
  - Count them: `.workflows-executions` agg by `createdAt` day / `workflowId` / `triggeredBy`.
  - Between demos, turn the Workers off **in the UI** (never via API on serverless), and turn them back on before demo_start.

## Elastic as an MCP server (Agent Builder)

`.mcp.json` registers the `elastic` server (`$KB/api/agent_builder/mcp`, OAuth, ~74 tools: ES|QL, alerts, attack discovery, AlertZero actions, workflows…). Generated by `scripts/07_setup_mcp.sh` from `.env`.
Full recipe, errors seen (`sso.forbidden`, `VALIDATION.OAUTH`) and how to redo it when switching projects: **`docs/MCP_SETUP.md`** (read it only when you need it).

## Gotchas (already cost time; don't repeat them)

- **`multipass exec` with a non-zero exit** can hang or retry. Always end the remote command with `\ntrue` or `|| true`, and use `</dev/null`. The `X()` helper in the scripts already does this.
- **`pgrep -f` / `pkill -f "<pattern>"` inside `bash -c`** match their own command line, so `pkill` kills its own shell. Use `"[.]nodeupd[.]py"`-style patterns. For long-running processes use `systemd-run --unit=...` and `systemctl is-active`.
- **systemd-logind `RemoveIPC`** deletes a user's `/dev/shm` files when their SSH session closes. Download and run in the **same** session, or as root.
- **Mac bash is 3.2**: no `declare -A`. Mac `tar` adds xattrs (warnings in the VM), so set `COPYFILE_DISABLE=1`.
- **Bash quoting**: inside double-quoted strings passed to `X`, escape `\$` for variables that must expand on the remote side (e.g. `\$i`).
- **ES date math**: `now-0.5h` is invalid; use minutes (`now-30m`).
- **FP noise design**: Triage marks TTPs that are malicious in themselves (e.g. `base64 -d | sh`) as TP/inconclusive even if they are "IT". The FPs that do get closed are **managed configuration** jobs: repetitive, from cron, under `/opt/acme-it`, with a "Managed by" header. Old noise alerts were deleted with `_delete_by_query` on `.alerts-security.alerts-default`.
- **On web-prod01 the attacker creates `sysupd` with UID 0**, so Defend attributes some root processes to `sysupd`. This is expected.
- **If the Mac or the desktop app shuts down**, the VMs stop. Run `multipass start ...`; the agents reconnect on their own, and the C2 is started by `lib_c2.sh` (called by the attack scripts).

- **Attack Discovery storage on Serverless** is `.adhoc.alerts-security.attack.discovery.alerts-default` (+ `.alerts-security.attack.discovery.alerts-default`), WITHOUT the `.internal.` prefix used on stateful. 98 deletes both. Read them with `GET /api/attack_discovery/_find`.
- **Never run several `lib_c2.sh` at once**: they overwrite the same tarball and `multipass exec` on ext-host spins at 100% CPU forever. 09 only deploys the C2 if `az-c2`/`az-listener` are not active.
- **Rules list**: `GET /api/detection_engine/rules/_find?per_page=600&filter=alert.attributes.enabled:true` works; adding `&fields=...` returns 500.
- **Designing triggers**: read the rule query first. `Potential Data Exfiltration Through Curl` excludes `http://192.168*` (use `ext-host`). `Potential Shadow File Read…` is *new_terms* and won't fire (cis-audit already reads shadow on every host).

## How to work on this project

1. **Get oriented** with `scripts/status.sh` and `scripts/alerts_summary.sh 60` before touching anything. Read only the script you are going to change.
2. **Every change to the lab goes into a script**, numbered and idempotent, with a header comment that says what it does and how to use it. Don't leave steps done "by hand". When you discover an API, record it in this file.
3. **Validate end to end**: generate data, then `06_run_workers_now.sh`, then `status.sh`. Check that the proposal shows up, not just that the script ran. The LLM gives proposals different names on each run.
4. **Long waits**: use `run_in_background` with an `until` loop that ends on every terminal state (completed|failed|cancelled…), never a foreground `sleep`.
5. **Secrets**: the API key only lives in `.env`. Lab credentials are fake (`AKIAZZDEMO…`, `npm_DEMO…`) and that is intentional.
6. **Update `docs/DEMO_GUIDE.md`** (and README.md if the run steps change) whenever the story, the scripts or the checklist change.

## Subagents (save tokens)

The main session (Opus) designs, decides and verifies. Delegate mechanical or exploratory work to **Sonnet** subagents (`model: sonnet`), in the background and in parallel when the tasks are independent:

| Task | Subagent |
|---|---|
| Provisioning, apt, agent install, Fleet setup | `.claude/agents/lab-operator.md` |
| Finding internal APIs/routes and Elastic docs (read only) | `.claude/agents/elastic-researcher.md` |
| A new attack scenario or FP noise from a spec | `lab-operator`, with an explicit spec: hosts, phases, which rules it should trigger |

A good brief for a subagent: what to do, which VMs and which files it may touch, what not to touch (other VMs, Fleet, AlertZero), the gotchas above that apply, and what to report (ids, counts, failures). Don't give two agents the same VMs or files at the same time. A subagent's report is a claim, not proof: check it with `status.sh`, `alerts_summary.sh` or the Fleet API before calling something done.
