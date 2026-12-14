# AlertZero – Demo environment (Elastic Security Serverless)

Kibana: your project's URL (`KB` in `.env`).
API key and endpoints in `.env` (template: `.env.example`). All scripts are in `scripts/` and read the key from there.

## 1. Lab (multipass on your Mac)

Servers with 2 GB of RAM and 2 vCPU (+2 GB of swap), attacker with 1 GB: ~9 GB in total. multipass assigns the IPs and they change from one Mac to another; the scripts always use hostnames. Setup from scratch: README, "First time: set up the lab on your Mac".

| VM (multipass) | Hostname | Role in the story | Agent |
|---|---|---|---|
| az-dev-ws01 | **dev-ws01** | Laptop of `mgarcia` (developer, payments-portal project) | Elastic Agent + Defend |
| az-ci-build01 | **ci-build01** | CI server, user `jenkins` | Elastic Agent + Defend |
| az-web-prod01 | **web-prod01** | Public web server (nginx), user `deploy` | Elastic Agent + Defend |
| az-db-prod01 | **db-prod01** | PostgreSQL + backups in `/srv/backups` | Elastic Agent + Defend |
| az-attacker | **ext-host** | Attacker infrastructure: fake C2 on :8080, listener on :4444 | — |

Fleet policy **"AlertZero Demo - Linux Servers"**: Elastic Defend EDR Complete (**everything in detect mode**, nothing is blocked), System, Osquery Manager and Auditd Manager. Agent 9.5.7 GA (arm64 or x86_64, depending on the Mac), the highest version Fleet offers on Serverless.
Rules: the 2,366 prebuilt ones installed and the 444 Linux ones on Defend/System enabled, plus "Endpoint Security (Elastic Defend)".

## 2. The stories (real telemetry, harmless simulations)

### Campaign A — npm supply chain → RAT → lateral movement (dev-ws01 → ci-build01)
1. `mgarcia` installs the trojanized `@acme-ui/date-pickr 4.2.1`. Its `postinstall` decodes a base64 URL and runs `curl … | sh`.
2. Stage 2 copies `python3` to `~/.cache/.node-gyp/nodeupd` (hidden binary) and starts a **RAT** that beacons to `ext-host:8080`.
3. Triple persistence: the user's crontab, the user systemd unit `node-gyp-update.service` and `.bashrc`.
4. Reconnaissance from the RAT (`id`, `/etc/passwd`, `ps`, `sudo -l`…).
5. **Credential theft**: `~/.aws/credentials`, `~/.npmrc`, `~/.git-credentials` and the SSH key → `tar` → exfiltration with `curl -T`.
6. Interactive **reverse shells** (bash with `/dev/tcp` and python) to `ext-host:4444`.
7. **Lateral movement**: SSH with the stolen key to `jenkins@ci-build01`, where the same RAT is reinstalled.
8. On ci-build01: CI secrets (`.docker/config.json`), backdoor account `svc-ci-cache` in the `sudo` group (via base64 | sudo sh), attacker key in `/root/.ssh/authorized_keys`, reading of `/etc/shadow` and exfiltration.

### Campaign B — SSH brute force → escalation → Linux ransomware (web-prod01 → db-prod01)
1. **SSH brute force** from ext-host (users admin, root, ubuntu and deploy; ~48 attempts) and then a valid login as `deploy` (`Summer2026!`).
2. Reconnaissance: `sudo -l`, **SUID enumeration** and reading `config.php` (DB credentials and a hint about the backup key).
3. Tools in `/dev/shm` (`kworkerd`, which poses as a kernel thread) and **escalation to root with `sudo find -exec`** (GTFOBins, through a misconfigured sudoers).
4. Evasion: history wiping (`HISTFILE`, `rm .bash_history`, symlink to /dev/null), `iptables -F`, **auditd stop**, `@reboot` cron and a `sysupd` user with UID 0.
5. **Lateral movement** to db-prod01 as `dbadmin` with root's backup key, and exfiltration of `/srv/backups/finance`.
6. **Impact**: `systemctl stop postgresql`, backups encrypted with openssl to `*.zlck` plus `README_RESTORE_FILES.txt`. The website (`/var/www/html/app`) is also encrypted.

### False-positive noise — "acme-cfgmgmt" (all 4 hosts, cron every 5 min)
`/opt/acme-it/cfgmgmt/bin/acme-cfgmgmt` is the IT configuration manager, Puppet/Ansible-pull style. It re-renders managed files with atomic writes (tmp + mv), always with the same content and the header `# Managed by acme-cfgmgmt`:
- `/etc/cron.d/acme-logrotate` → *Cron Job Created or Modified*
- `/etc/sudoers.d/acme-itops` → *Sudoers File Activity*
- `/root/.ssh/authorized_keys` (`acme-itops-bastion0X` keys) → *SSH Authorized Keys File Activity*
- `/etc/systemd/system/acme-node-exporter.service` → *Systemd Service Created*

**Those same rules also fire in the attacks** (the RAT's crontab, the attacker's key in root, the persistence systemd unit, sudoers). This shows that Triage separates TP from FP within a single rule.
In addition, `cis-audit.sh` (every 30 min) does a SUID enumeration and a review of `/etc/shadow` (CIS benchmark, ticket ITOPS-2291).

What to expect: Triage closes these alerts as FP and Rule Tuning proposes exceptions (process `acme-cfgmgmt`, parent `cron`).

## 3. AlertZero configuration applied (`scripts/05_enable_alertzero.sh`)

| Worker | Autonomy | Schedule | Reason |
|---|---|---|---|
| Alert Triage | **Supervised** | 15m | Closes the FPs on its own → "Closed actions" |
| Attack Discovery | **Supervised** | 1h | Hands the attacks over to Forensics automatically |
| Endpoint Analysis (Forensics) | **Manual** | — | Leaves "Isolate host" and "Kill process" **pending your approval** (human-on-the-loop) |
| Rule Tuning | Assisted | 1h (24h recommended) | Exception proposals in Configure |
| Rule Coverage | Assisted | 1h (24h recommended) | Proposals to enable or create rules (they come from Hunt) |
| Continuous Threat Hunt | Manual | 4h | Hunts based on threat reports (Elastic Security Labs, CISA…) |

`contextEngine:enabled`, `workflows:ui:showManagedWorkflows` and the **Alert analysis workflow** (Anthropic Claude Sonnet 4.6 connector, with conversations so that "Open chat" works) are also enabled. Each Worker runs with its own service account `alertzero_<worker>` (role `_alertzero_<worker>` on Serverless). On Serverless they are created when the Workers are turned on from the UI; `05` only looks them up and applies the autonomy.

> **Credits:** Rule Coverage is ~65 % of the LLM tokens. With a 1h schedule it re-runs every hour while new alerts keep coming in. `demo_start.sh` already launches Coverage and Tuning by hand, so set them to 24h in the UI. `scripts/llm_usage.sh` shows the consumption.

> To tighten the autonomy live: AlertZero → Watches → Forensics Watch → Endpoint Analysis → Manual/Supervised.

## 4. Demo day checklist

The step-by-step runbook is in **[README.md](../README.md)**. In short:
1. **T-60 min**: `scripts/demo_start.sh` (~25-35 min). It starts from zero: VMs, AlertZero reset, attacks, FP noise and Watches, waits until there are proposals and stops the noise cron.
2. **T-20 min**: `scripts/demo_check.sh` (or Pre-flight in the panel); check Closed, Respond and Configure in Kibana, and create the **escalation** (e.g. "Demo-Escalation – npm Supply-Chain to RAT").
3. **Afterwards**: `scripts/demo_stop.sh` removes the noise and stops the VMs. Don't leave them running between demos: it is what spends the most credits. Then **turn the Workers off in the UI** (Security → AlertZero): even with the VMs stopped, they keep billing ~24 ECU/day in `Workflow Execution`. Turn them back on before `demo_start.sh` (demo_check flags ✘ if any is off).

## 5. Talk track adapted to this environment

| Moment in the talk track | What to show here |
|---|---|
| "Wall of alerts" | Security → Alerts, last 24 h, no filters: more than 200 alerts on 4 Linux hosts, with TP and FP mixed together |
| Closed actions / FP | AlertZero → Proposed actions → **Closed**: "ACME IT Ops" alerts closed by Triage. "Open chat" shows the reasoning (cron parent, `/opt/acme-it`, the same command on all 4 hosts, change ticket) |
| Rule tuning | **Configure**: exception for `config-agent.sh` and `cis-audit.sh` in *Base64 Decoded Payload…*, *SUID/SGUID Enumeration* and *Shadow File Read* |
| TPs → Attack Discovery | Two attacks: "npm supply chain → RAT → lateral to CI" and "SSH brute force → root → ransomware on db-prod01" |
| Forensics / Respond | **Respond**: isolate dev-ws01, ci-build01 and db-prod01, kill `nodeupd` and `kworkerd`. If you approve one live, the isolation is real through Defend (visible in Endpoints) |
| Hunt / Detection gaps | Proposals tied to threat reports (depends on the ingested feeds: Elastic Security Labs, CISA…) |
| Cost / model | Stack Management → Feature Settings → AlertZero (model tiers). In Workflows (managed ones visible), open "Alert Triage" to show the deterministic steps versus the AI ones |

## 6. Scripts

| Script | What it does |
|---|---|
| `panel.sh` | **Web panel** (http://127.0.0.1:8765) with all the actions, live console and state |
| `demo_check.sh` | Pre-flight GO / GO with warnings / NO-GO per act |
| `09_scenarios.sh list\|run <id>\|clean <id>\|clean-all` | Short on-demand scenarios (see `scenarios.json`) |
| `demo_start.sh [--keep]` | **Starts the demo from zero** (or without a reset with `--keep`) and waits until there are proposals |
| `demo_stop.sh` | Stops the FP noise and the VMs, shows the day's tokens and warns about Workers that are still on |
| `wf_cost.sh [days]` | Workflow executions per day and estimated cost in ECU (what serverless bills) |
| `llm_usage.sh [days]` | LLM tokens per day and per workflow (credits) |
| `98_reset_alertzero.sh [--yes]` | Resets AlertZero to zero (alerts, proposals, investigations, fingerprints) |
| `00_refresh_demo_data.sh` | Alias of `demo_start.sh --keep` |
| `01_provision_vms.sh` | Creates the VMs, provisions them, creates the Fleet policy and installs the agent (first time only). `hosts`: refreshes `/etc/hosts` in the VMs |
| `01b_detection_rules.sh` | Installs the prebuilt rules and enables the Linux ones (first time only) |
| `02_attack_npm_supplychain.sh [fast]` | Campaign A (~10 min; with `fast` ≈ 4 min, the one demo_start uses) |
| `03_attack_linux_ransomware.sh [fast]` | Campaign B (~7 min; with `fast` ≈ 2 min) |
| `04_fp_noise.sh start\|burst N\|stop` | FP noise |
| `05_enable_alertzero.sh` | Service accounts, Workers and required settings |
| `06_run_workers_now.sh [triage discovery tuning coverage hunt\|all]` | Runs Workers on demand |
| `99_restore_victims.sh` | Cleans up the artifacts and releases the isolated hosts |
| `status.sh`, `alerts_summary.sh [min]` | Diagnostics |

## 7. Changing clusters

The lab is designed for a **Serverless Security** project (a stateful 9.6 snapshot cluster was used before). Each person uses their own.

1. Change `KB`, `ES` and `FLEET_URL` in `.env`. If the API key in `.env` is not valid on the new project, create another one and put it in `.env`. Get ES and Fleet from `GET /api/fleet/outputs` and `GET /api/fleet/fleet_server_hosts`.
2. `01_provision_vms.sh` creates the policy and leaves the agents on the new Fleet:
   - If the agent already has the `AGENT_VERSION` version, it re-enrolls it in place.
   - If it has another version, it uninstalls and reinstalls it.
   - There is no need to recreate the VMs.
   - On Serverless it uses the highest GA version from `GET /api/fleet/agents/available_versions`. Endpoint 9.6.0-SNAPSHOT fails against Serverless ES (HTTP 410). For a stateful snapshot cluster: `AGENT_VERSION=9.6.0-SNAPSHOT`.
3. `01b_detection_rules.sh`.
4. **Serverless only, manual step in the UI:** log in with your user, go to Security → AlertZero and turn on the 6 Workers. This creates their service accounts. It cannot be done with an API key: it fails with "Provided credential is not compatible with UIAM".
5. On the same screen set the demo autonomy **from the UI**: Triage manual or supervised, Discovery supervised, Endpoint Analysis manual, Tuning and Coverage assisted, Hunt manual.
   - **On Serverless, don't touch the Workers through the API.** Doing so left the scheduled tasks failing with `AUTHENTICATION.API_KEY` and triggered an alert to the IAM team.
   - Then `05_enable_alertzero.sh` (on Serverless it only applies the settings) and `demo_start.sh`.
   - If the "These Workers reported problems" banner appears with `AUTHENTICATION.API_KEY` errors, turn each Worker off and on again in the UI.

**Models (on Serverless, UI only):** in Stack Management → Feature Settings → AlertZero, set Claude in the tiers. By default AlertZero takes the project's first EIS model (on `alert-zero` it was `.openai-gpt-6-sol`), and with it Attack Discovery produced 0 attacks. You can check the configuration with `KBV=1 kb GET /internal/search_inference_endpoints/settings`.

**Attack Discovery takes a couple of passes:** it analyzes the 100 most recent open alerts. Until Triage closes the `acme-cfgmgmt` noise, the campaigns' TPs stay outside that batch. On `alert-zero` it took 2 Triage passes and 2-3 Discovery passes; `demo_start.sh` re-runs Triage and Discovery every 8 min while Respond still has no proposals.

If, right after re-enrolling, Defend stays in STARTING with "Elasticsearch connection is down (backoff…)", restart `ElasticEndpoint` in the VMs.

## 8. Observed notes

- On web-prod01, the attacker creates `sysupd` with UID 0, so Defend attributes some root processes to `sysupd` (including those of `acme-cfgmgmt`). It plays well in the demo: "the attacker created a second UID 0".
- Triage also closes as FP the discovery alerts generated by the lab's own scripts (`multipass exec` as `ubuntu`). That is correct.
- If you shut down the Mac or the app and the VMs stop: `multipass start az-dev-ws01 az-ci-build01 az-web-prod01 az-db-prod01 az-attacker`. The agents reconnect on their own. `00_refresh_demo_data.sh` already starts them.

Everything is simulated. The "malware" is a copy of `python3` that runs harmless scripts, the C2 is a local HTTP server and the credentials are fake (`AKIAZZDEMO…`, `npm_DEMO…`).
