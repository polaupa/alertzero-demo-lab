#!/usr/bin/env python3
"""Local control panel for the AlertZero demo (stdlib only). Started by ../panel.sh.

- Serves index.html at http://127.0.0.1:8765 (localhost only).
- Runs ONLY actions from a closed list (ACTIONS + scenarios from ../scenarios.json): never arbitrary commands.
- Each action is a job: live output, stop button, log in ../../logs/panel/.
- /api/state summarizes the lab (VMs, agents, alerts, proposals) by reading Kibana/ES with the API key from ../../.env.
"""
import json, os, re, signal, subprocess, threading, time, urllib.request, ssl, sys
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.dirname(HERE)
ROOT = os.path.dirname(SCRIPTS)
LOGDIR = os.path.join(ROOT, "logs", "panel")
os.makedirs(LOGDIR, exist_ok=True)
PORT = int(os.environ.get("PANEL_PORT", "8765"))
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
VMS = ["az-dev-ws01", "az-ci-build01", "az-web-prod01", "az-db-prod01", "az-attacker"]


def load_env():
    env = {}
    for line in open(os.path.join(ROOT, ".env")):
        m = re.match(r"\s*(?:export\s+)?([A-Z_]+)=(.*)", line)
        if m:
            env[m.group(1)] = m.group(2).strip().strip('"').strip("'")
    for k in ("KB", "ES"):
        env[k] = env.get(k, "").rstrip("/")
    return env


ENV = load_env()
CTX = ssl.create_default_context()


def http(base, method, path, body=None, internal=False):
    h = {"Authorization": "ApiKey " + ENV["ELASTIC_API_KEY"], "Content-Type": "application/json",
         "kbn-xsrf": "true", "x-elastic-internal-origin": "kibana",
         "elastic-api-version": "1" if internal else "2023-10-31"}
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(ENV[base] + path, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=20, context=CTX) as r:
            return json.loads(r.read() or b"{}")
    except Exception as e:  # noqa: BLE001 — the panel must never crash on a failed read
        return {"_error": str(e)[:200]}


# ---------------------------------------------------------------- actions (closed list)
def O(id, phase, icon, label, argv, duration, impact, desc, when, confirm=None, exclusive=False):
    return {"id": id, "group": "ops", "phase": phase, "icon": icon, "label": label, "argv": argv, "duration": duration,
            "impact": impact, "desc": desc, "when": when, "confirm": confirm, "exclusive": exclusive}


def A(id, group, icon, label, argv, desc="", confirm=None, exclusive=False):
    return {"id": id, "group": group, "icon": icon, "label": label, "argv": argv, "desc": desc, "confirm": confirm, "exclusive": exclusive}


# UI text in English (the customer may see the screen). All script output is English too.
ACTIONS = [
    # --- full campaigns (customer-facing)
    A("camp_a", "camp", "📦", "Poisoned npm Package → RAT → CI Pivot", ["./02_attack_npm_supplychain.sh", "fast"],
      "A developer installs a trojanized npm package. A RAT steals AWS, npm, GitHub and SSH credentials, opens reverse shells "
      "and pivots to the CI server, where it creates a backdoor account. dev-ws01 → ci-build01 · ~4 min."),
    A("camp_b", "camp", "🔐", "SSH Brute Force → Linux Ransomware", ["./03_attack_linux_ransomware.sh", "fast"],
      "Brute force on the public web server, root via a misconfigured sudo rule, defense evasion, a jump to the database, "
      "exfiltration of finance backups and encryption. web-prod01 → db-prod01 · ~2 min."),
    A("camp_c", "camp", "⛏️", "Jenkins RCE → Fleet-wide Cryptominer", ["./08_attack_cicd_cryptominer.sh", "fast"],
      "An exposed Jenkins console leaks the CI/CD deploy key; the same implant is pushed to every server and a disguised "
      "miner starts fleet-wide. All 4 hosts · ~4 min. Implants keep running until 'Clean up victims'."),
    # --- AlertZero workers (customer-facing)
    A("w_triage", "watch", "🧠", "Alert Triage", ["./06_run_workers_now.sh", "triage"], "Classifies every alert as true or false positive and closes the noise."),
    A("w_discovery", "watch", "🧩", "Attack Discovery", ["./06_run_workers_now.sh", "discovery"], "Groups related alerts into attacks and hands them to Forensics."),
    A("w_tuning", "watch", "🎛️", "Rule Tuning", ["./06_run_workers_now.sh", "tuning"], "Proposes scoped exceptions for noisy rules, with a backtest."),
    A("w_hunt", "watch", "🔎", "Threat Hunt", ["./06_run_workers_now.sh", "hunt"], "Turns threat-intel reports into hunts over your telemetry."),
    A("w_coverage", "watch", "🛡️", "Rule Coverage", ["./06_run_workers_now.sh", "coverage"], "Finds detection gaps and proposes rules to enable or create."),
    # --- presenter-only lab operations. phase: before|during|after|maint · impact: read|change|wipe
    O("vms_start", "before", "🖥️", "Start lab VMs", ["multipass", "start"] + VMS, "~1 min", "change",
      "Powers on the 5 multipass VMs: the 4 protected servers and the attacker host (ext-host). Elastic Agents reconnect to Fleet by themselves within 1-2 minutes.",
      "The Mac was restarted, or you ran 'Shut down lab' earlier. 'Prepare demo' also does this, so you rarely need it alone."),
    O("demo_start", "before", "🚀", "Prepare demo from scratch", ["./demo_start.sh"], "25-35 min", "wipe",
      "1) Starts the VMs and waits for the 4 agents. 2) Wipes all AlertZero state (alerts, attacks, proposals, investigations). "
      "3) Re-applies the AlertZero settings. 4) Cleans the victims, starts the IT noise and runs campaigns A and B. "
      "5) Runs Alert Triage and waits one detection-rule cycle. 6) Runs Attack Discovery, Rule Tuning, Threat Hunt and Rule Coverage once, "
      "re-running only what is missing until Closed, Respond and Configure all have proposals. 7) Stops the IT noise.",
      "About 60 minutes before the demo. Leave it running; it prints its progress and ends with 'DEMO READY'.",
      "This wipes ALL AlertZero state (alerts, proposals, investigations) and rebuilds the demo. Continue?", True),
    O("demo_check", "before", "✅", "Pre-flight check", ["./demo_check.sh"], "~20 s", "read",
      "Checks every act of the talk track: VMs and agents, Workers enabled, alert volume, false positives auto-closed, a tuning proposal, "
      "attacks reconstructed, isolation proposals in Respond, coverage proposals and failed workflows. Ends with GO, GO with warnings or NO-GO, "
      "and the plan B for anything missing.",
      "20 minutes before the demo, and again right before you share your screen."),
    O("demo_start_keep", "before", "➕", "Add fresh activity (no reset)", ["./demo_start.sh", "--keep"], "25-35 min", "change",
      "Same as 'Prepare demo from scratch' but keeps the current AlertZero state: it only adds a new round of attacks, noise and Worker runs.",
      "A rehearsal went well and you want more recent activity without losing what is already there.", None, True),
    O("status", "during", "📋", "AlertZero status", ["./status.sh"], "~5 s", "read",
      "Lists the proposals in each category (Respond, Configure, Investigate, Closed), the number of investigations and the latest workflow runs with their errors.",
      "Something looks empty in the AlertZero UI and you want to know whether the Workers ran or failed."),
    O("alerts60", "during", "📈", "Alerts in the last hour", ["./alerts_summary.sh", "60"], "~5 s", "read",
      "Counts the alerts of the last hour per detection rule and per host.",
      "You just launched an attack and want to confirm which rules fired before opening Kibana."),
    O("w_all", "during", "⚙️", "Run all Workers now", ["./06_run_workers_now.sh", "all"], "starts in seconds · results in 5-20 min", "change",
      "Triggers Alert Triage, Attack Discovery, Rule Tuning, Rule Coverage and Threat Hunt immediately instead of waiting for their schedules.",
      "Proposals are missing and you can't wait for the next scheduled run."),
    O("noise_burst", "during", "🛠️", "IT noise: one burst", ["./04_fp_noise.sh", "burst", "2"], "~1-2 min", "change",
      "Runs 'acme-cfgmgmt', the legitimate IT configuration-management tool, twice on the 4 servers: it rewrites sudoers, cron, SSH keys and a systemd unit. "
      "These trigger the same rules as the attacker, which is what Alert Triage must recognise and close as false positives.",
      "The Closed tab has no false-positive closures. Run it, wait 5 min, then run Alert Triage."),
    O("demo_stop", "after", "⏹️", "Shut down lab", ["./demo_stop.sh"], "~1 min", "change",
      "Stops the IT noise and powers off the 5 VMs. Nothing is deleted: AlertZero state stays in Elastic, and the demo is ready to resume with 'Start lab VMs'.",
      "Right after the demo. With the VMs off nothing new is ingested, so Workers stay idle.", "Power off the lab VMs?", True),
    O("restore", "after", "🧽", "Clean up victims", ["./99_restore_victims.sh"], "~1 min", "change",
      "Removes everything the attacks left on the hosts: implants, persistence, backdoor users, encrypted files, scenario artifacts. Restarts stopped services and releases any host isolated by Elastic Defend.",
      "After you approved an isolation in a rehearsal, or before re-running a campaign. 'Prepare demo' already does it.",
      "Clean up the hosts and release any isolation?", True),
    O("sc_clean_all", "after", "🧼", "Clean up all scenarios", ["./09_scenarios.sh", "clean-all"], "~20 s", "change",
      "Removes the artifacts of the 7 short scenarios only (portal, persistence files, SUID copies, temp files) and restores syslog.",
      "You launched several scenarios and want the hosts tidy, without touching the campaigns."),
    O("reset", "maint", "♻️", "Reset AlertZero", ["./98_reset_alertzero.sh", "--yes"], "~30 s", "wipe",
      "Cancels running AlertZero workflows and deletes alerts, attack discoveries, proposals, investigations, attack fingerprints and impact data. "
      "Rules, Worker settings, threat-intel reports and agents are not touched.",
      "You want an empty AlertZero without generating new activity. 'Prepare demo' already does this.",
      "This deletes all AlertZero state. Continue?", True),
    O("noise_start", "maint", "⏱️", "IT noise: every 5 min", ["./04_fp_noise.sh", "start"], "seconds", "change",
      "Installs a cron job on the 4 servers that runs the IT tool every 5 minutes. It keeps creating alerts (and Worker activity) until stopped.",
      "You want continuous realistic noise for a long session. Remember to stop it."),
    O("noise_stop", "maint", "🔇", "IT noise: stop", ["./04_fp_noise.sh", "stop"], "seconds", "change",
      "Removes the IT-noise cron job from the 4 servers. Existing alerts stay.", "After 'IT noise: every 5 min'."),
    O("llm_usage", "maint", "🪙", "LLM token usage (7 days)", ["./llm_usage.sh", "7"], "~5 s", "read",
      "Sums the LLM tokens used by AlertZero workflows per day and shows the most expensive workflows.",
      "Someone asks what the AI part costs, or you want to see how busy the Workers were."),
]


def scenarios():
    try:
        return json.load(open(os.path.join(SCRIPTS, "scenarios.json")))
    except Exception:  # noqa: BLE001
        return []


def resolve(action_id, live=False):
    for a in ACTIONS:
        if a["id"] == action_id:
            return dict(a)
    for s in scenarios():
        if action_id == "scclean_" + s["id"]:
            return {"id": action_id, "group": "scen", "icon": "🧼", "label": "Clean up: " + s["title"], "argv": ["./09_scenarios.sh", "clean", s["id"]], "exclusive": False}
        if action_id == "sc_" + s["id"]:
            argv = ["./09_scenarios.sh", "run", s["id"]]
            if live:  # live mode: after the scenario, wait one rule cycle and launch Triage + Discovery
                argv = ["bash", "-c", "./09_scenarios.sh run \"$0\" && echo && echo '[live mode] waiting 6 min for the detection rule cycle, then Alert Triage + Attack Discovery...' "
                        "&& sleep 360 && ./06_run_workers_now.sh triage discovery", s["id"]]
            return {"id": action_id, "group": "scen", "icon": s.get("icon", "⚡"), "label": s["title"] + (" (live)" if live else ""), "argv": argv, "host": s.get("host"), "exclusive": False}
    return None


# ---------------------------------------------------------------- jobs
JOBS, LOCK = {}, threading.Lock()


class Job:
    def __init__(self, action):
        self.id = time.strftime("%H%M%S") + "-" + action["id"]
        self.action, self.started, self.ended, self.rc = action, time.time(), None, None
        self.out, self.path = [], os.path.join(LOGDIR, time.strftime("%Y%m%d_") + self.id + ".log")
        self.proc = subprocess.Popen(action["argv"], cwd=SCRIPTS, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     stdin=subprocess.DEVNULL, start_new_session=True, env={**os.environ, "TERM": "dumb"})
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        with open(self.path, "w") as f:
            for raw in iter(self.proc.stdout.readline, b""):
                line = ANSI.sub("", raw.decode("utf-8", "replace"))
                self.out.append(line); f.write(line); f.flush()
        self.rc = self.proc.wait(); self.ended = time.time()

    def running(self):
        return self.ended is None

    def info(self):
        return {"id": self.id, "action": self.action["id"], "label": self.action["label"], "icon": self.action.get("icon"), "group": self.action["group"],
                "host": self.action.get("host"), "started": self.started, "ended": self.ended, "rc": self.rc,
                "running": self.running(), "lines": len(self.out)}


def start_job(action_id, live=False):
    a = resolve(action_id, live)
    if not a:
        return None, "unknown action"
    with LOCK:
        running = [j for j in JOBS.values() if j.running()]
        if any(j.action.get("exclusive") for j in running):
            return None, "A lab operation is running (%s). Wait or stop it." % [j.action["label"] for j in running if j.action.get("exclusive")][0]
        if a.get("exclusive") and running:
            return None, "'%s' needs everything else to be finished first (%s)." % (a["label"], ", ".join(j.action["label"] for j in running))
        if any(j.action["id"] == a["id"] for j in running):
            return None, "'%s' is already running." % a["label"]
        j = Job(a); JOBS[j.id] = j
        return j, None


# ---------------------------------------------------------------- lab state (cached)
_state = {"t": 0, "data": None}


def compute_state():
    def vms():
        try:
            out = subprocess.run(["multipass", "list", "--format", "json"], capture_output=True, timeout=15).stdout
            return {v["name"]: v["state"] for v in json.loads(out)["list"] if v["name"].startswith("az-")}
        except Exception as e:  # noqa: BLE001
            return {"_error": str(e)}

    def agents():
        pol = http("KB", "GET", "/api/fleet/agent_policies?perPage=100")
        pid = next((p["id"] for p in pol.get("items", []) if p["name"] == "AlertZero Demo - Linux Servers"), None)
        if not pid:
            return {"online": 0, "total": 0}
        ag = http("KB", "GET", '/api/fleet/agents?perPage=20&kuery=policy_id:"%s"' % pid).get("items", [])
        return {"online": sum(1 for a in ag if a.get("status") == "online"), "total": len(ag),
                "hosts": {a.get("local_metadata", {}).get("host", {}).get("hostname", "?"): a.get("status") for a in ag}}

    def alerts():
        q = {"size": 0, "query": {"range": {"@timestamp": {"gte": "now-24h"}}},
             "aggs": {"h1": {"filter": {"range": {"@timestamp": {"gte": "now-60m"}}}},
                      "open": {"filter": {"term": {"kibana.alert.workflow_status": "open"}}},
                      "rules": {"cardinality": {"field": "kibana.alert.rule.name"}}}}
        r = http("ES", "POST", "/.alerts-security.alerts-default/_search", q)
        ag = r.get("aggregations", {})
        return {"h24": r.get("hits", {}).get("total", {}).get("value", 0), "h1": ag.get("h1", {}).get("doc_count", 0),
                "open": ag.get("open", {}).get("doc_count", 0), "rules": ag.get("rules", {}).get("value", 0)}

    def props(cat):
        path = "/internal/alertzero/proposals/" + ("closed" if cat == "closed" else "category/" + cat)
        r = http("KB", "GET", path, internal=True)
        return {"total": r.get("total", 0), "titles": [p.get("title") for p in r.get("proposals", [])[:12]]}

    def ad():
        r = http("KB", "GET", "/api/attack_discovery/_find?per_page=8&sort_field=@timestamp&sort_order=desc")
        return {"total": r.get("total", len(r.get("data", []))), "titles": [d.get("title") for d in r.get("data", [])]}

    with ThreadPoolExecutor(8) as ex:
        f = {"vms": ex.submit(vms), "agents": ex.submit(agents), "alerts": ex.submit(alerts), "ad": ex.submit(ad),
             "respond": ex.submit(props, "respond"), "configure": ex.submit(props, "configure"),
             "investigate": ex.submit(props, "investigate"), "closed": ex.submit(props, "closed")}
        return {k: v.result() for k, v in f.items()} | {"t": time.time()}


def state():
    if time.time() - _state["t"] > 10 or _state["data"] is None:
        _state["data"], _state["t"] = compute_state(), time.time()
    return _state["data"]


def job_alerts(j):
    host = j.action.get("host")
    if not host:
        return {"rules": []}
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(j.started - 30))
    q = {"size": 0, "query": {"bool": {"filter": [{"term": {"host.name": host}}, {"range": {"@timestamp": {"gte": since}}}]}},
         "aggs": {"r": {"terms": {"field": "kibana.alert.rule.name", "size": 40}},
                  "v": {"terms": {"field": "kibana.alert.workflow_tags", "include": "az:(true_positive|false_positive|inconclusive)"}}}}
    r = http("ES", "POST", "/.alerts-security.alerts-default/_search", q)
    ag = r.get("aggregations", {})
    return {"host": host, "since": since, "total": r.get("hits", {}).get("total", {}).get("value", 0),
            "rules": [{"name": b["key"], "n": b["doc_count"]} for b in ag.get("r", {}).get("buckets", [])],
            "verdicts": {b["key"].split(":")[1]: b["doc_count"] for b in ag.get("v", {}).get("buckets", [])}}


# ---------------------------------------------------------------- HTTP
class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, obj, ctype="application/json"):
        body = obj if isinstance(obj, bytes) else json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Cache-Control", "no-store")
        self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        p = self.path.split("?")[0]
        qs = dict(x.split("=", 1) for x in self.path.split("?", 1)[1].split("&")) if "?" in self.path else {}
        if p in ("/", "/index.html", "/guide"):
            page = "guide.html" if p == "/guide" else "index.html"
            return self.send(200, open(os.path.join(HERE, page), "rb").read(), "text/html; charset=utf-8")
        if p == "/api/config":
            acts = [{k: v for k, v in a.items() if k != "argv"} for a in ACTIONS]
            return self.send(200, {"kb": ENV.get("KB"), "actions": acts, "scenarios": scenarios()})
        if p == "/api/state":
            return self.send(200, state())
        if p == "/api/jobs":
            return self.send(200, [j.info() for j in sorted(JOBS.values(), key=lambda j: -j.started)])
        m = re.match(r"/api/jobs/([\w-]+)/(log|alerts)$", p)
        if m and m.group(1) in JOBS:
            j = JOBS[m.group(1)]
            if m.group(2) == "log":
                frm = int(qs.get("from", "0"))
                return self.send(200, {"from": frm, "lines": j.out[frm:frm + 2000], "info": j.info()})
            return self.send(200, job_alerts(j))
        self.send(404, {"error": "not found"})

    def do_POST(self):
        if self.headers.get("Origin") not in (None, "http://127.0.0.1:%d" % PORT, "http://localhost:%d" % PORT):
            return self.send(403, {"error": "origin"})  # prevents another website from launching actions through the browser
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}")
        if self.path == "/api/run":
            j, err = start_job(body.get("action", ""), bool(body.get("live")))
            _state["t"] = 0
            return self.send(409 if err else 200, {"error": err} if err else j.info())
        m = re.match(r"/api/jobs/([\w-]+)/stop$", self.path)
        if m and m.group(1) in JOBS:
            j = JOBS[m.group(1)]
            if j.running():
                try:
                    os.killpg(j.proc.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            return self.send(200, j.info())
        self.send(404, {"error": "not found"})


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    print("AlertZero panel at http://127.0.0.1:%d  (Ctrl+C to quit)" % PORT, flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        for j in JOBS.values():
            if j.running():
                os.killpg(j.proc.pid, signal.SIGTERM)
        sys.exit(0)
