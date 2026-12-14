#!/usr/bin/env bash
# Adds new activity WITHOUT deleting the AlertZero state (equivalent to demo_start.sh --keep)
exec "$(dirname "$0")/demo_start.sh" --keep
