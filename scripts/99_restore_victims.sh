#!/usr/bin/env bash
# Cleans up the artifacts of campaigns A, B and C so the demo can be repeated (does not touch Elastic).
set -uo pipefail
X() { local vm=$1; shift; multipass exec "$vm" -- sudo bash -c "$*"$'\n'true; }
# nodeupd implant (campaigns A and C) and xmrig miner (C): on all 4 hosts and for every affected user (C also installs it as root, deploy and dbadmin)
for vm in az-dev-ws01 az-ci-build01 az-web-prod01 az-db-prod01; do X $vm 'pkill -f "[.]nodeupd[.]py"; pkill -f "[.]xmrig[.]py"; for u in mgarcia jenkins deploy dbadmin root; do H=$(getent passwd $u | cut -d: -f6) || continue; [ -n "$H" ] || continue; crontab -u $u -l 2>/dev/null | grep -v nodeupd | crontab -u $u -; rm -rf $H/.cache/.node-gyp $H/.config/systemd/user/node-gyp-update.service; sed -i "/nodeupd/d" $H/.bashrc; done; rm -f /tmp/.sysinfo-* /tmp/.cache-1.tgz /tmp/.b.tgz
userdel -r svc-ci-cache 2>/dev/null; sed -i "/attacker@ext/d" /root/.ssh/authorized_keys 2>/dev/null; rm -rf /home/mgarcia/projects/payments-portal/node_modules /home/mgarcia/projects/payments-portal/package-lock.json; true' & done; wait
X az-web-prod01 'crontab -l 2>/dev/null | grep -v kworkerd | crontab -; userdel sysupd 2>/dev/null; sed -i "/^sysupd:/d" /etc/passwd /etc/shadow; rm -f /dev/shm/kworkerd /dev/shm/.k.py /dev/shm/.ib /dev/shm/.sh4d0w /home/deploy/.bash_history; rm -rf /var/www/html/app; systemctl start auditd 2>/dev/null; true'
X az-db-prod01 'rm -rf /srv/backups/* /dev/shm/kworkerd /dev/shm/.k.py; systemctl start postgresql; true'
"$(dirname "$0")"/09_scenarios.sh clean-all   # short scenarios (web portal, persistence, setcap/SUID, syslog...)
echo "Victims restored. The scenarios re-seed their data when they run."
# If a host was isolated during a rehearsal, release it (Elastic Defend release)
. "$(dirname "$0")/env.sh"
IDS=$(kb GET '/api/endpoint/metadata?pageSize=50' | jq -c '[.data[]|select(.metadata.Endpoint.state.isolation==true)|.metadata.agent.id]')
[ "$IDS" != "[]" ] && kb POST /api/endpoint/action/unisolate -d "{\"endpoint_ids\":$IDS,\"comment\":\"Demo reset\"}" | jq -c '{released:.data.agents}' || echo "No isolated hosts."
