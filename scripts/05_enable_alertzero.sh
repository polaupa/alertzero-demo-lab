#!/usr/bin/env bash
# Creates the AlertZero Workers' service accounts and enables them with the demo autonomy levels (idempotent).
# Serverless: does NOT touch Workers or service accounts (UI only: Security -> AlertZero). It only shows their state and applies the settings.
. "$(dirname "$0")/env.sh"; export KBV=1
FLAVOR=$(es GET / | jq -r '.version.build_flavor')
if [ "$FLAVOR" = serverless ]; then
  # Serverless (UIAM): DO NOT create service accounts or PATCH Workers via API.
  # - Wrong serviceAccountIds make UIAM's credentials/_exchange return 5xx and page the IAM team (it happened 2026-11-24).
  # - A PATCH made with an API key leaves the Workers' scheduled tasks with a credential UIAM rejects (AUTHENTICATION.API_KEY).
  # Turn on the Workers and set their autonomy ONLY from the UI (Security -> AlertZero -> Workers). Here: read-only check + settings.
  SERVERLESS=1
else
  for r in alert_triage attack_discovery endpoint_analysis rule_coverage rule_tuning threat_hunt; do
    kb POST /internal/security/service_account -d "{\"name\":\"alertzero_$r\",\"roles\":[\"alertzero_$r\"]}" | jq -c '{id,error:.message}'
  done
  sa_id() { echo "kibana/alertzero_$1"; }
fi
if [ "${SERVERLESS:-0}" = 1 ]; then
  echo "Serverless: Workers are not touched via API. Current state (configure them in the UI if needed):"
else
# PATCH needs settingsRevision (current, null on first apply) and settings.serviceAccountId
w() { local id=$1 sa extra=$3 rev
  sa=$(sa_id "$2")
  if [ -z "$sa" ]; then echo "!! $id: service account alertzero_$2 does not exist. On Serverless, enable the Workers in the UI (Security -> AlertZero) and re-run this script."; return; fi
  rev=$(kb GET /internal/alertzero/workers | jq -c --arg id "$id" '.workers[]|select(.id==$id)|.settingsRevision')
  kb PATCH "/internal/alertzero/workers/$id" -d "{\"enabled\":true,\"settingsRevision\":$rev,\"settings\":{\"serviceAccountId\":\"$sa\"$extra}}" | jq -c '{id:.worker.id, state:.worker.state, err:.message}'; }
w system-security-floor-alert-triage          alert_triage      ',"autonomy":"supervised","scheduleInterval":"15m"'
w system-security-floor-attack-discovery      attack_discovery  ',"autonomy":"supervised","scheduleInterval":"1h"'
w system-security-forensics-endpoint-analysis endpoint_analysis ',"autonomy":"manual"'
w system-security-detection-rule-tuning       rule_tuning       ',"autonomy":"assisted","scheduleInterval":"1h"'
w system-security-detection-rule-coverage     rule_coverage     ',"autonomy":"assisted","scheduleInterval":"1h"'
w system-security-hunt-continuous-threat-hunt threat_hunt       ',"autonomy":"manual"'
fi
kb GET /internal/alertzero/workers | jq -r '.workers[]|"\(.name)\t\(.enabled)\t\(.state)\t\(.settings.autonomy)\t\(.settings.scheduleInterval)\t\(.blockingReasons)"'
# Context Engine: required for the Attack Discovery -> Forensics handoff, Threat Hunt and Rule Coverage
kb POST /internal/kibana/settings -d '{"changes":{"contextEngine:enabled":true}}' | jq -c '.settings["contextEngine:enabled"]'
# Show managed workflows (to display them in the demo and be able to launch them by hand)
kb POST /internal/kibana/settings -d '{"changes":{"workflows:ui:showManagedWorkflows":true}}' >/dev/null
# Alert analysis workflow (required by Alert Triage), with Claude Sonnet 4.6 via EIS
kb PUT /internal/security_solution/alert_analysis_workflow/settings -d '{"workflowEnabled":true,"autoCloseEnabled":true,"autoCloseConfidenceScoreMinThreshold":0.85,"autoCloseConfidenceScoreMaxThreshold":1,"connectorId":"Anthropic-Claude-Sonnet-4-6","agentId":"elastic-ai-agent","createConversation":true,"usePrompt":false,"tagPrefix":"alert-analysis"}' | jq -c '.settings.workflowEnabled'
