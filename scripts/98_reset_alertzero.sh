#!/usr/bin/env bash
# Resets AlertZero to zero: cancels in-flight workflow executions and deletes alerts, Attack Discoveries,
# proposals, investigations, attack fingerprints and impact. Does NOT touch rules, Workers, settings,
# threat reports or agents. The fingerprints must be deleted: otherwise Attack Discovery treats new attacks as duplicates.
# Usage: ./98_reset_alertzero.sh          -> only shows what it would delete
#        ./98_reset_alertzero.sh --yes    -> deletes
. "$(dirname "$0")/env.sh"; unset KBV
# Attack Discovery: stateful uses .internal.[adhoc.]alerts-...; Serverless uses .[adhoc.]alerts-security.attack.discovery.alerts-default (no .internal)
IDX=".alerts-security.alerts-default .internal.alerts-security.attack.discovery.alerts-default-* .internal.adhoc.alerts-security.attack.discovery.alerts-default-* .alerts-security.attack.discovery.alerts-default .adhoc.alerts-security.attack.discovery.alerts-default .kibana-proposals-* ai-index-idx-security-investigations ai-index-idx-security-attack-fingerprints .kibana-investigation-impact-*"
for i in $IDX; do printf '%-75s %s\n' "$i" "$(es POST "/$i/_count?expand_wildcards=all&ignore_unavailable=true" -d '{}' | jq -r '.count')"; done
[ "${1:-}" = "--yes" ] || { echo "(dry-run) Add --yes to delete."; exit 0; }
echo "Cancelling unfinished workflow executions..."
for w in $(es POST '/.workflows-executions/_search?size=0' -d '{"query":{"terms":{"status":["running","pending","queued","waiting","waiting_for_input","waiting_for_child"]}},"aggs":{"w":{"terms":{"field":"workflowId","size":200}}}}' | jq -r '.aggregations.w.buckets[].key'); do
  kb POST "/api/workflows/workflow/$w/executions/cancel" -d '{}' >/dev/null && echo "  cancel $w"
done
sleep 5
for i in $IDX; do printf '%-75s deleted=%s\n' "$i" "$(es POST "/$i/_delete_by_query?expand_wildcards=all&ignore_unavailable=true&refresh=true&conflicts=proceed" -d '{"query":{"match_all":{}}}' | jq -r '.deleted')"; done
echo "AlertZero reset to zero."
