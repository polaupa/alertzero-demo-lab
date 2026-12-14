#!/usr/bin/env python3
"""Create (idempotently) Defend/System/Osquery/Auditd package policies on an agent policy.
Defend: EDR Complete preset, all protections forced to 'detect'. Usage: fleet_integrations.py <policy_id>"""
import json, os, ssl, sys, urllib.request
KB = os.environ["KB"]; KEY = os.environ["ELASTIC_API_KEY"]; POLICY = sys.argv[1]
def kb(method, path, body=None):
    req = urllib.request.Request(KB + path, method=method, data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "ApiKey " + KEY, "kbn-xsrf": "true", "x-elastic-internal-origin": "kibana",
                 "elastic-api-version": "2023-10-31", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r: return json.load(r)
    except urllib.error.HTTPError as e:
        return {"error": e.code, "body": e.read().decode()[:1500]}
def pkg_version(n): return kb("GET", f"/api/fleet/epm/packages/{n}")["item"]["version"]
def existing(name):
    for p in kb("GET", "/api/fleet/package_policies?perPage=200")["items"]:
        if p["name"] == name and POLICY in p["policy_ids"]: return p
def create(name, pkg, body_extra=None):
    p = existing(name)
    if p: print(name, "exists", p["id"]); return p
    body = {"name": name, "policy_ids": [POLICY], "namespace": "default", "package": {"name": pkg, "version": pkg_version(pkg)}}
    body.update(body_extra or {})
    r = kb("POST", "/api/fleet/package_policies", body)
    if "item" not in r: print(name, "FAILED", r); return None
    print(name, "created", r["item"]["id"]); return r["item"]

# --- Elastic Defend
d = create("Elastic Defend - AlertZero", "endpoint", {"inputs": [{"type": "endpoint", "enabled": True, "streams": [],
     "config": {"integration_config": {"value": {"type": "endpoint", "endpointConfig": {"preset": "EDRComplete"}}}}}]})
if d:
    d = kb("GET", f"/api/fleet/package_policies/{d['id']}")["item"]
    pol = d["inputs"][0]["config"]["policy"]["value"]
    def force_detect(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "mode" and v in ("prevent", "off", "detect"): o[k] = "detect"
                elif k == "prevent" and isinstance(v, bool): o[k] = False
                else: force_detect(v)
        elif isinstance(o, list):
            for x in o: force_detect(x)
    for os_ in ("linux", "mac", "windows"):
        force_detect(pol.get(os_, {}))
        # keep popups quiet / harmless
        pol[os_].setdefault("popup", {})
        for prot in pol[os_]["popup"].values():
            if isinstance(prot, dict) and "enabled" in prot: prot["enabled"] = False
        for k in ("process", "file", "network", "session_data", "tty_io"):
            if k in pol["linux"].get("events", {}): pol["linux"]["events"][k] = True
    # linux: ensure no protection left in prevent
    for k in ("malware", "memory_protection", "behavior_protection"):
        if k in pol["linux"]: pol["linux"][k]["mode"] = "detect"; pol["linux"][k].setdefault("supported", True)
    body = {k: d[k] for k in ("name", "namespace", "description", "policy_ids", "package", "inputs", "enabled") if k in d}
    body["inputs"] = [{"type": i["type"], "enabled": i["enabled"], "streams": i.get("streams", []), "config": i["config"]} for i in d["inputs"]]
    r = kb("PUT", f"/api/fleet/package_policies/{d['id']}", body)
    print("defend updated:", "ok" if "item" in r else r)
    chk = kb("GET", f"/api/fleet/package_policies/{d['id']}")["item"]["inputs"][0]["config"]["policy"]["value"]
    print(json.dumps({o: {k: v.get("mode") for k, v in chk[o].items() if isinstance(v, dict) and "mode" in v} for o in ("linux", "mac", "windows")}))
    print(json.dumps({"linux_events": chk["linux"]["events"]}))

create("system-alertzero", "system")
create("osquery_manager-alertzero", "osquery_manager")
create("auditd_manager-alertzero", "auditd_manager")
