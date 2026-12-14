#!/usr/bin/env bash
# STARTS THE DEMO FROM SCRATCH (~25-35 min; it used to take 45-60). Run it ~1 h before the demo and let it finish.
#   1 VMs up  2 agents online  3 AlertZero reset  4 AlertZero config  5 FP noise + attacks A and B (fast mode)
#   6 Triage right away + wait one rule cycle  7 Discovery/Tuning/Hunt/Coverage ONCE and wait for proposals,
#     re-running only the Worker that is missing  8 stop the noise cron (no longer needed, and it would burn tokens until the demo)
# Usage: ./demo_start.sh            (from scratch)
#        ./demo_start.sh --keep     (does not wipe the AlertZero state, only adds new activity)
# Timing: RULE_WAIT (s, default 360) = wait after the attacks so the rules (every 5 min) generate the alerts.
set -uo pipefail; cd "$(dirname "$0")"; . ./env.sh; unset KBV; mkdir -p ../logs
T0=$(date +%s); RULE_WAIT=${RULE_WAIT:-360}
step() { printf '\n\033[1;34m== [%s +%dm] %s\033[0m\n' "$(date +%T)" $(( ($(date +%s)-T0)/60 )) "$*"; }
cnt() { KBV=1 kb GET "/internal/alertzero/proposals/$1" | jq -r '.total // 0'; }
alerts() { es POST '/.alerts-security.alerts-default/_count' -d '{"query":{"range":{"@timestamp":{"gte":"now-60m"}}}}' | jq .count; }
VMS="az-dev-ws01 az-ci-build01 az-web-prod01 az-db-prod01 az-attacker"
POLICY=$(kb GET '/api/fleet/agent_policies?perPage=100' | jq -r '.items[]|select(.name=="AlertZero Demo - Linux Servers")|.id')

step "1/8 Starting VMs"; multipass start $VMS; multipass list | grep az-
./01_provision_vms.sh hosts >/dev/null || echo "  WARNING: could not refresh /etc/hosts on the VMs"   # multipass DHCP IPs

step "2/8 Waiting for the 4 agents to be online in Fleet"
for i in $(seq 1 60); do on=$(kb GET "/api/fleet/agents?perPage=20&kuery=policy_id:\"$POLICY\"" | jq '[.items[]|select(.status=="online")]|length'); echo "  online: $on/4"; [ "$on" = 4 ] && break; sleep 5; done

if [ "${1:-}" != "--keep" ]; then step "3/8 AlertZero reset"; ./98_reset_alertzero.sh --yes; else step "3/8 (--keep) no reset"; fi

step "4/8 Verifying the AlertZero configuration (idempotent)"; ./05_enable_alertzero.sh 2>&1 | grep -v "already exists"

step "5/8 Generating activity: restore + FP noise + campaigns A and B in fast mode (~4 min)"
./99_restore_victims.sh
./04_fp_noise.sh start
./04_fp_noise.sh burst 2 >/dev/null 2>&1 &
./02_attack_npm_supplychain.sh fast > ../logs/attack_A.log 2>&1 &
./03_attack_linux_ransomware.sh fast > ../logs/attack_B.log 2>&1 &
wait; grep -h "completed" ../logs/attack_A.log ../logs/attack_B.log

# Triage now: the burst noise already has alerts, and closing it early leaves room for the TPs in the 100 alerts Discovery sees.
step "6/8 Triage now + wait one rule cycle ($((RULE_WAIT/60)) min) for the attack alerts to appear"
./06_run_workers_now.sh triage >/dev/null
for i in $(seq 1 $((RULE_WAIT/60))); do sleep 60; echo "  alerts in the last hour: $(alerts)"; done

step "7/8 Discovery, Tuning, Hunt and Coverage (once) and wait for proposals (up to 35 min)"
./06_run_workers_now.sh discovery tuning hunt coverage >/dev/null
for i in $(seq 1 35); do sleep 60; c=$(cnt closed); r=$(cnt category/respond); f=$(cnt category/configure)
  echo "  [$(date +%T)] closed=$c respond=$r configure=$f"
  [ "$c" -ge 3 ] && [ "$r" -ge 2 ] && [ "$f" -ge 1 ] && break
  # Every 8 min re-run ONLY what is missing (never Coverage: it is the Worker that burns the most tokens and one pass is enough)
  if [ $((i % 8)) = 0 ]; then
    again=""; [ "$c" -lt 3 ] && again="triage"
    [ "$r" -lt 2 ] && again="triage discovery"   # Discovery again: once Triage closes the noise, the TPs fall within its 100 alerts
    [ "$f" -lt 1 ] && again="$again tuning"
    echo "  re-running: $again"; ./06_run_workers_now.sh $again >/dev/null
  fi; done

step "8/8 Stopping the FP noise cron (the alerts are already there; this avoids more alerts and tokens until the demo)"
./04_fp_noise.sh stop
step "Final state"; ./status.sh | head -30
printf '\n\033[1;32mDEMO READY in %d min.\033[0m Remember: create the escalation and do NOT approve the Respond proposals until the demo.\n' $(( ($(date +%s)-T0)/60 ))
printf 'When the demo is over: ./demo_stop.sh (stops the VMs and stops ingesting data).\n'
