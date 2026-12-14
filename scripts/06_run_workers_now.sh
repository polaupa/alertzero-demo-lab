#!/usr/bin/env bash
# Runs AlertZero Workers on demand (without waiting for their schedule).
# Usage: ./06_run_workers_now.sh [triage] [discovery] [tuning] [coverage] [hunt] | all   (default: triage discovery)
. "$(dirname "$0")/env.sh"; unset KBV
wf() { case $1 in triage) echo system-security-floor-alert-triage-default;; discovery) echo system-security-floor-attack-discovery-default;;
  tuning) echo system-security-detection-rule-tuning-default;; coverage) echo system-security-detection-rule-coverage-default;;
  hunt) echo system-security-hunt-continuous-threat-hunt-default;; esac; }
sel="$*"; [ -z "$sel" ] && sel="triage discovery"; [ "$sel" = all ] && sel="triage discovery tuning coverage hunt"
for k in $sel; do echo "$k -> $(kb POST /api/workflows/workflow/$(wf $k)/run -d '{"inputs":{}}' | jq -c .)"; done
