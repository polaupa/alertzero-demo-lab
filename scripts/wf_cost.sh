#!/usr/bin/env bash
# Serverless cost of the AlertZero workflows (read only). On serverless the bill charges every "Workflow Execution"
# (0.0131 ECU/execution, Dec 2026 invoice): with the VMs stopped the enabled Workers keep running ~1,800/day (~24 ECU/day),
# 80% of them Endpoint Analysis (every minute). EIS LLM tokens do not show up on the bill.
# Usage: ./wf_cost.sh [days]      (default 1): executions per day + estimated ECU, top workflows today, enabled Workers.
#        ./wf_cost.sh --brief     one line (used by demo_check.sh).
# Output is in English: demo_stop/demo_check launch it and they are shown in the panel. Turn Workers off ONLY in the UI (see CLAUDE.md).
. "$(dirname "$0")/env.sh"; unset KBV
PRICE=0.0131
TODAY='{"query":{"range":{"createdAt":{"gte":"now/d"}}},"aggs":{"w":{"terms":{"field":"workflowId","size":5}}}}'
if [ "$1" = --brief ]; then
  n=$(es POST '/.workflows-executions/_search?size=0&track_total_hits=true' -d "$TODAY" | jq '.hits.total.value')
  on=$(KBV=1 kb GET /internal/alertzero/workers | jq '[.workers[]|select(.enabled==true)]|length')
  printf '%s workflow executions today (UTC) ≈ %s ECU; %s Workers enabled\n' "${n:-?}" "$(printf %.2f "$(echo "${n:-0} * $PRICE" | bc)")" "$on"
  exit 0
fi
D=${1:-1}
echo "Workflow executions per day (UTC), ~$PRICE ECU each:"
es POST '/.workflows-executions/_search?size=0' -d "{\"query\":{\"range\":{\"createdAt\":{\"gte\":\"now-$((D-1))d/d\"}}},\"aggs\":{\"d\":{\"date_histogram\":{\"field\":\"createdAt\",\"calendar_interval\":\"day\"}}}}" |
  jq -r --argjson p "$PRICE" '.aggregations.d.buckets[]|"  \(.key_as_string[0:10])  \(.doc_count) runs  ≈ \(.doc_count*$p*100|floor/100) ECU"'
echo "Top workflows today:"
es POST '/.workflows-executions/_search?size=0' -d "$TODAY" | jq -r '.aggregations.w.buckets[]|"  \(.doc_count)\t\(.key|sub("^system-security-";""))"'
on=$(KBV=1 kb GET /internal/alertzero/workers | jq -r '[.workers[]|select(.enabled==true)|.name]|join(", ")')
if [ -n "$on" ]; then
  printf '\033[33m▲ Workers still enabled: %s\n  They keep running (and billing) with the VMs stopped, ~24 ECU/day. Between demos turn them off in\n  Security → AlertZero (UI only, never via API on serverless), and back on before demo_start.\033[0m\n' "$on"
else
  echo "✔ All Workers disabled: no scheduled workflow executions."
fi
