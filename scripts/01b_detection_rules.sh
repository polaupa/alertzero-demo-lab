#!/usr/bin/env bash
# Installs all prebuilt rules and enables the Linux ones (Elastic Defend + System, no ML) + the Defend promotion rule.
. "$(dirname "$0")/env.sh"
KBV=1 kb POST /internal/detection_engine/prebuilt_rules/installation/_perform -d '{"mode":"ALL_RULES"}' --max-time 600 | jq -c '.summary'
Q='alert.attributes.tags:"OS: Linux" AND (alert.attributes.tags:"Data Source: Elastic Defend" OR alert.attributes.tags:"Data Source: System") AND NOT alert.attributes.params.type:machine_learning'
kb POST /api/detection_engine/rules/_bulk_action -d "$(jq -n --arg q "$Q" '{action:"enable",query:$q}')" --max-time 300 | jq -c '.attributes.summary'
kb POST /api/detection_engine/rules/_bulk_action -d '{"action":"enable","query":"alert.attributes.params.ruleId:\"9a1a2dae-0b5f-4c3d-8305-a268d404c306\""}' | jq -c '.attributes.summary'
