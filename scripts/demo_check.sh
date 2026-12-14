#!/usr/bin/env bash
# Demo PRE-FLIGHT: checks that every act of the talk track has what it needs and gives a verdict: GO / GO with warnings / NO-GO.
# Read only (changes nothing). Use it at T-20 min, after demo_start.sh. The panel (panel.sh) also launches it.
# Output is in English: it is shown in the panel, which may be on a shared screen.
# Uso: ./demo_check.sh
. "$(dirname "$0")/env.sh"; unset KBV
ok=0; warn=0; bad=0
G() { printf '  \033[32m✔\033[0m %s\n' "$*"; ok=$((ok+1)); }
W() { printf '  \033[33m▲\033[0m %s\n' "$*"; warn=$((warn+1)); }
B() { printf '  \033[31m✘\033[0m %s\n' "$*"; bad=$((bad+1)); }
H() { printf '\n\033[1m%s\033[0m\n' "$*"; }
P() { KBV=1 kb GET "/internal/alertzero/proposals/$1"; }

H "Lab"
run=$(multipass list --format csv 2>/dev/null | grep -c '^az-.*,Running,')
[ "$run" = 5 ] && G "5/5 VMs running" || B "VMs running: $run/5 → Lab operations: Start lab VMs"
POLICY=$(kb GET '/api/fleet/agent_policies?perPage=100' | jq -r '.items[]|select(.name=="AlertZero Demo - Linux Servers")|.id')
on=$(kb GET "/api/fleet/agents?perPage=20&kuery=policy_id:\"$POLICY\"" | jq '[.items[]|select(.status=="online")]|length')
[ "$on" = 4 ] && G "4/4 Elastic Agents online" || B "Agents online: $on/4 → wait 2 min after starting the VMs; if still offline: multipass restart az-<vm>"
iso=$(kb GET '/api/endpoint/metadata?pageSize=50' | jq -r '[.data[]|select(.metadata.Endpoint.state.isolation==true)|.metadata.host.hostname]|join(",")')
[ -z "$iso" ] && G "No host isolated yet" || W "Hosts ALREADY isolated: $iso (approved in a rehearsal? Clean up victims releases them)"
KBV=1 kb GET /internal/alertzero/workers | jq -r '.workers[]|"\(.name)|\(.enabled)|\(.settings.autonomy)|\(.blockingReasons|tostring)"' | while IFS='|' read -r n e a br; do
  if [ "$e" != true ]; then echo "B|Worker $n is disabled (enable it in Security → AlertZero)"; elif [ "$br" != "[]" ] && [ "$br" != null ]; then echo "W|Worker $n reports problems: $br"; else echo "G|Worker $n ($a)"; fi
done > "${TMPDIR:-/tmp}/.az_workers"; while IFS='|' read -r l m; do $l "$m"; done < "${TMPDIR:-/tmp}/.az_workers"

H "Act 1 — The wall of alerts"
A=$(es POST '/.alerts-security.alerts-default/_search?size=0' -d '{"query":{"range":{"@timestamp":{"gte":"now-24h"}}},"aggs":{"r":{"cardinality":{"field":"kibana.alert.rule.name"}},"h":{"terms":{"field":"host.name","size":10}}}}')
n=$(echo "$A" | jq '.hits.total.value'); r=$(echo "$A" | jq '.aggregations.r.value'); hs=$(echo "$A" | jq -r '[.aggregations.h.buckets[]|"\(.key)=\(.doc_count)"]|join(" ")')
[ "${n:-0}" -ge 80 ] && G "$n alerts in 24 h from $r distinct rules ($hs)" || B "Only ${n:-0} alerts in 24 h → Prepare demo from scratch"

H "Act 3 — False positives closed automatically (Closed)"
C=$(P closed); c=$(echo "$C" | jq '.total // 0')
fp=$(echo "$C" | jq '[.proposals[]?|select(.title|test("false positive";"i"))]|length')
[ "$fp" -ge 1 ] && G "$c closed proposals, $fp false-positive closures (e.g. \"$(echo "$C" | jq -r '[.proposals[]?|select(.title|test("false positive";"i"))][0].title')\")" || B "No false-positive closures in Closed → IT noise: one burst, wait 5 min, run Alert Triage"
[ "$c" -gt 25 ] && W "Closed has $c proposals: many near-duplicates dilute the message (the IT noise ran for a long time)"

H "Act 4 — Rule Tuning (Configure)"
F=$(P category/configure)
t=$(echo "$F" | jq -r '[.proposals[]?|select(.title|test("exclu|exception|tune";"i"))|.title]|.[0] // empty')
[ -n "$t" ] && G "Tuning: \"$t\"" || W "No tuning proposal → run Rule Tuning (~10 min)"

H "Acts 5/6 — Attacks and response (Attack Discovery → Respond)"
D=$(kb GET '/api/attack_discovery/_find?per_page=50&sort_field=@timestamp&sort_order=desc')
nd=$(echo "$D" | jq '.total // (.data|length)')
if [ "${nd:-0}" = 0 ]; then B "0 attacks discovered → run Alert Triage, then Attack Discovery"
else G "$nd Attack Discoveries"; echo "$D" | jq -r '.data[:6][]|"      · \(.title) (\(.alert_ids|length) alerts)"'
  [ "$nd" -gt 8 ] && W "Many discoveries ($nd): the story is fragmented. In the demo, focus on the 2-3 most complete ones"; fi
R=$(P category/respond); nr=$(echo "$R" | jq '.total // 0')
rh=$(echo "$R" | jq -r '[.proposals[]?|.title]|join(" | ")')
[ "$nr" -ge 1 ] && G "Respond ($nr): $rh" || B "Respond is empty → run Attack Discovery and wait 10 min"
echo "$rh" | grep -qE "web-prod01|db-prod01" && G "Campaign B (ransomware) has a response proposal" || W "Campaign B has no proposal in Respond"
echo "$rh" | grep -qE "dev-ws01|ci-build01" && G "Campaign A (npm → RAT) has a response proposal" || W "Campaign A has no proposal in Respond → in act 6 use the dev-ws01 investigation/discovery (plan B)"
pend=$(echo "$R" | jq '[.proposals[]?|select(.status!="pending")]|length')
[ "$pend" = 0 ] || W "$pend Respond proposals are no longer pending (approved or rejected already)"

H "Act 9 — Hunt and coverage"
cv=$(echo "$F" | jq -r '[.proposals[]?|select(.title|test("detection rule";"i"))]|length')
[ "$cv" -ge 1 ] && G "$cv rule proposals (Coverage)" || W "No coverage proposals → run Threat Hunt and Rule Coverage (15-20 min)"
I=$(P category/investigate); echo "  · Investigate: $(echo "$I" | jq -r '[.proposals[]?|.title]|join(" | ")')"

H "Workflow health (last 2 h)"
fails=$(es POST '/.workflows-executions/_search?size=0' -d '{"query":{"bool":{"filter":[{"term":{"status":"failed"}},{"range":{"createdAt":{"gte":"now-2h"}}}]}},"aggs":{"w":{"terms":{"field":"workflowId","size":5}}}}' | jq -r '[.aggregations.w.buckets[]|"\(.key)=\(.doc_count)"]|join(" ")')
[ -z "$fails" ] && G "No failed runs" || W "Failures: $fails (details: index .workflows-executions, field error.message)"

H "Serverless cost"
echo "  · $("$(dirname "$0")"/wf_cost.sh --brief 2>/dev/null || echo 'n/a')"

H "Verdict"
if [ $bad -gt 0 ]; then printf '  \033[1;31mNO-GO\033[0m: %d errors, %d warnings. Fix the ✘ items before the demo.\n' $bad $warn
elif [ $warn -gt 0 ]; then printf '  \033[1;33mGO with warnings\033[0m: %d warnings. Read the ▲ items and prepare the plan B for those acts.\n' $warn
else printf '  \033[1;32mGO\033[0m: everything is ready.\n'; fi
echo "  Remember: create the escalation (act 7) and do NOT approve anything in Respond before the demo."
