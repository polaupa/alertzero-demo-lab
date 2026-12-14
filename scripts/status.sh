#!/usr/bin/env bash
# AlertZero status: proposals by category, closed ones, investigations and the latest workflow executions
. "$(dirname "$0")/env.sh"; export KBV=1
for c in respond configure investigate; do kb GET /internal/alertzero/proposals/category/$c | jq -r --arg c "$c" '"\($c): \(.total)", (.proposals[]?|"   - \(.title)")'; done
kb GET /internal/alertzero/proposals/closed | jq -r '"closed: \(.total)", (.proposals[]?|"   - \(.title)")' | head -15
echo "investigations: $(kb GET /internal/alertzero/investigations/count | jq -c .total)"
es POST '/.workflows-executions/_search?size=12&sort=createdAt:desc' -d '{"_source":["workflowId","status","createdAt","error.message"],"query":{"bool":{"must_not":{"term":{"workflowId":"system-security-forensics-endpoint-analysis-default"}}}}}' | jq -r '.hits.hits[]._source|"  \(.createdAt[11:19]) \(.status)\t\(.workflowId) \(.error.message // "" | .[0:120])"'
