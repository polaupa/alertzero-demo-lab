#!/usr/bin/env bash
# AlertZero LLM token usage (what spends EIS credits in Elastic), summed from .workflows-step-executions.
# Usage: ./llm_usage.sh [days]   (default 7): tokens per day and top workflows over that period.
. "$(dirname "$0")/env.sh"; unset KBV
D=${1:-7}
es POST '/.workflows-step-executions/_search?size=0' -d "{\"query\":{\"range\":{\"startedAt\":{\"gte\":\"now-${D}d/d\"}}},
 \"aggs\":{\"d\":{\"date_histogram\":{\"field\":\"startedAt\",\"calendar_interval\":\"day\"},\"aggs\":{\"t\":{\"sum\":{\"field\":\"usage.totalTokens\"}}}},
 \"w\":{\"terms\":{\"field\":\"workflowId\",\"size\":10,\"order\":{\"t\":\"desc\"}},\"aggs\":{\"t\":{\"sum\":{\"field\":\"usage.totalTokens\"}}}}}}" |
jq -r '"Tokens per day:", (.aggregations.d.buckets[]|"  \(.key_as_string[0:10])  \(.t.value/1000|floor)K"),
       "Top workflows (last days):", (.aggregations.w.buckets[]|select(.t.value>0)|"  \(.t.value/1000|floor)K\t\(.key)")'
