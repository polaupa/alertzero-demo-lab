#!/usr/bin/env bash
# Summary of security alerts by rule and host (last N minutes, default 1440)
. "$(dirname "$0")/env.sh"
es POST '/.alerts-security.alerts-default/_search?size=0' -d "{\"query\":{\"range\":{\"@timestamp\":{\"gte\":\"now-${1:-1440}m\"}}},\"aggs\":{\"r\":{\"terms\":{\"field\":\"kibana.alert.rule.name\",\"size\":60},\"aggs\":{\"h\":{\"terms\":{\"field\":\"host.name\"}}}}}}" | jq -r '"TOTAL \(.hits.total.value)", (.aggregations.r.buckets[]|"\(.doc_count)\t\(.key)\t\([.h.buckets[].key]|join(","))")'
