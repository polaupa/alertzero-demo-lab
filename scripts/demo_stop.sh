#!/usr/bin/env bash
# Stops the demo when it is over: removes the FP noise and stops the VMs (with no VMs there is no ingestion or new alerts, and the
# scheduled Workers burn almost no tokens). The AlertZero state in Elastic is kept.
# NOTE: enabled Workers keep billing "Workflow Execution" (~24 ECU/day) with the VMs stopped. At the end it reports
# (wf_cost.sh) which ones are still enabled: turn them off in the UI (Security → AlertZero), never via API.
# To resume: ./demo_start.sh (from scratch) or ./demo_start.sh --keep
cd "$(dirname "$0")"
./04_fp_noise.sh stop
multipass stop az-dev-ws01 az-ci-build01 az-web-prod01 az-db-prod01 az-attacker && multipass list | grep az-
./llm_usage.sh 1
./wf_cost.sh 1
