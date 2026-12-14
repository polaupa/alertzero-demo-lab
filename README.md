# AlertZero demo: how to run it

Elastic Security **AlertZero** lab (Serverless Security project) with 5 multipass VMs on your Mac.
- **[docs/DEMO_SCRIPT.md](docs/DEMO_SCRIPT.md)**: extended customer talk track (acts, what to say and do, tough questions, plan B, cheat sheet).
- **[docs/DEMO_GUIDE.md](docs/DEMO_GUIDE.md)**: how the lab is built, the stories and the AlertZero configuration.
- **docs/**: also the intro slides (`docs/AlertZero - Intro (EN).pptx` in English, `docs/AlertZero - Intro.pptx` in Spanish) and [MCP_SETUP.md](docs/MCP_SETUP.md) (connect Claude to the Elastic project).

- Kibana: your project's URL (`KB` in `.env`). The Kibana login is your own.
- Credentials: API key in `.env` (not committed to git; template in `.env.example`).

---

## First time: set up the lab on your Mac

Each person uses **their own Serverless Security project** and their own VMs. Nothing here is shared.

**Requirements**
- macOS (Apple Silicon or Intel; the script picks the arm64 or x86_64 agent depending on your Mac).
- `brew install --cask multipass` and `brew install jq` (python3 and curl already come with macOS).
- **~9 GB of free RAM** with the lab running: 4 servers of 2 GB and the 1 GB attacker, each with 2 GB of swap. If you have RAM to spare, you can raise it with `VM_MEM=4G ./01_provision_vms.sh` (only when creating the VMs).
- ~25 GB of free disk.
- An **Elastic Cloud Serverless Security** project with AlertZero, and an Elasticsearch/Kibana **API key** for the project with admin permissions (Fleet, rules, AlertZero).

**Steps** (about 30-40 min the first time):

```bash
cp .env.example .env            # and fill in ELASTIC_API_KEY, KB, ES and FLEET_URL
cd scripts
./01_provision_vms.sh           # creates the 5 VMs, provisions them, creates the Fleet policy and installs the agents
./01b_detection_rules.sh        # installs the prebuilt rules and enables the Linux ones
```

Then, **in the Kibana UI** (it cannot be done through the API on Serverless):
1. Security → AlertZero: turn on the 6 Workers with your user and set the demo autonomy (Triage and Discovery supervised, Endpoint Analysis manual, Tuning and Coverage assisted, Hunt manual).
2. Stack Management → Feature Settings → AlertZero: pick a Claude model in the tiers (with other models Attack Discovery may not find attacks).

And to finish: `./05_enable_alertzero.sh` (applies the remaining settings) and you can continue with *Demo day*.
Optional: connect Claude Code to the project through MCP, see [docs/MCP_SETUP.md](docs/MCP_SETUP.md).

> ⚠️ The scripts simulate real attacks (RAT, ransomware, cryptominer) harmlessly and **only inside the lab VMs**. Run them only against your demo project.

---

## The easy way: the panel

```bash
cd scripts && ./panel.sh
```

Open http://127.0.0.1:8765, in English and Elastic-styled so you can share your screen. The **Presenter mode** switch (top right, or the **P** key) shows the *talking points* of each scenario, the *Lab operations* section (each operation explains what it does, when to use it, how long it takes and its impact) and the link to **How this demo works** (http://127.0.0.1:8765/guide), the technical guide for the presenter: architecture, what happens between *Launch* and a proposal, Workers, hosts, scenarios and troubleshooting. With it off, the customer only sees scenarios, campaigns, Workers and the detections. Everything is one click away: prepare and finish the demo, pre-flight, campaigns, **live scenarios** (each one triggers a different family of alerts), Watches and FP noise. It has a live console, the lab state (VMs, agents, alerts, proposals) and, for each scenario, the rules that fire and the Triage verdict. Keep the terminal open while you use it.

The same steps are below on the command line.

---

## Demo day: start from zero

### T-60 min: a single command

```bash
cd scripts && ./demo_start.sh
```

It takes 25 to 35 minutes. Let it finish; it prints its progress as it goes:

| Step | What it does | Duration |
|---|---|---|
| 1 | Starts the 5 VMs | 1 min |
| 2 | Waits for the 4 Elastic Agents to be online | 1-2 min |
| 3 | **Resets AlertZero to zero**: deletes alerts, attack discoveries, proposals, investigations and attack fingerprints, and cancels in-flight workflows | 1 min |
| 4 | Reapplies the AlertZero configuration (Workers, autonomy, settings) | seconds |
| 5 | Cleans the victims, starts the FP noise and launches campaigns A (npm → RAT) and B (ransomware) in parallel, in `fast` mode | ~4 min |
| 6 | Launches Triage right away (closes the noise) and waits one rule cycle | 6 min |
| 7 | Launches Discovery, Tuning, Hunt and Coverage **once**. Waits until there are proposals in Closed, Respond and Configure; every 8 min it re-runs only the missing Worker (never Coverage) | 10-35 min |
| 8 | Stops the FP noise cron: the alerts are already there, so no tokens are spent until the demo | seconds |

It ends with `DEMO READY` and the state of the proposals.

### T-20 min: checks

`./demo_check.sh` (or "Pre-flight" in the panel) goes act by act and gives **GO / GO with warnings / NO-GO**, with the plan B for anything missing. Then, in Kibana:

1. **Security → Alerts** (last 24 h): there are 100-200 alerts on dev-ws01, ci-build01, web-prod01 and db-prod01.
2. **AlertZero → Proposed actions**:
   - **Closed**: several "Close N alerts … as false positive" and the correlated attack.
   - **Respond**: "Isolate host …" and "Analyst recommendation". **Do not approve anything**; you do that live.
   - **Configure**: "Exclude Acme config tool…" (Rule Tuning) and "Enable detection rule" (Rule Coverage).
3. **Create the escalation** from an investigation (e.g. "Demo-Escalation – npm Supply-Chain to RAT"), so the collaboration part is ready.
4. Keep these tabs open: Alerts, AlertZero, Watches, Workflows and Stack Management → Feature Settings.

If anything is missing, run `./status.sh`. To give the Watches another push: `./06_run_workers_now.sh triage discovery tuning`.

### After the demo

```bash
cd scripts && ./demo_stop.sh
```

It removes the FP noise and stops the VMs: with no new data the scheduled Watches spend almost no tokens. It shows the day's LLM tokens. The AlertZero state stays in Elastic.

**Don't leave the VMs running between demos.** With the VMs and the noise active, Rule Coverage re-runs every hour and spends 6-8 M tokens a day. `./llm_usage.sh 7` shows consumption per day and per workflow.

**Turn the Workers off between demos (in the UI).** What weighs most on the serverless bill is `Workflow Execution` (0.0131 ECU per execution), not tokens. With the Workers on, even with the VMs stopped, there are ~1,800 executions a day (~24 ECU/day); 80 % of them are Endpoint Analysis, which runs every minute. `demo_stop.sh` warns which Workers are still on. Turn them off in Security → AlertZero (never through the API on serverless) and turn them back on before `demo_start.sh`. `./wf_cost.sh 7` shows the executions and the estimated cost per day.

---

## Other scenarios

| I want to… | Command (from `scripts/`) |
|---|---|
| Rehearse without losing what is already there (add new activity) | `./demo_start.sh --keep` |
| Only reset AlertZero to zero | `./98_reset_alertzero.sh` (dry-run) → `./98_reset_alertzero.sh --yes` |
| Release a host I isolated in a rehearsal | `./99_restore_victims.sh` |
| Repeat just one attack | `./02_attack_npm_supplychain.sh fast` / `./03_attack_linux_ransomware.sh fast` |
| Force the Watches now | `./06_run_workers_now.sh all` |
| See the state | `./status.sh` · `./alerts_summary.sh 60` |
| See LLM token usage (credits) | `./llm_usage.sh [days]` |
| Launch a short scenario (another alert family) | `./09_scenarios.sh list` → `./09_scenarios.sh run <id>` → `./09_scenarios.sh clean <id>` |
| The Mac or the app was shut down | `./demo_start.sh --keep` (or just `multipass start …`; the agents reconnect on their own) |

## Common problems

- **Respond is empty at the end**: Attack Discovery → Forensics takes a while. Wait 5-10 min or run `./06_run_workers_now.sh discovery`. Check the failures with `./status.sh` (last column).
- **Closed has no FPs**: the noise needs a couple of cron cycles (every 5 min). Run `./04_fp_noise.sh burst 3` and then `./06_run_workers_now.sh triage tuning`.
- **An agent is offline**: `multipass restart az-<vm>` and wait 1 min.
- **Proposal names change** between runs because the LLM writes them. Search by category and host, not by exact title.

## Set everything up again or on another cluster

See `docs/DEMO_GUIDE.md` §7. Order: `01_provision_vms.sh` → `01b_detection_rules.sh` → (Serverless: turn on the Workers in the UI) → `05_enable_alertzero.sh` → `demo_start.sh`.
To work on this project with Claude, `CLAUDE.md` explains the architecture, the APIs and the subagents.
