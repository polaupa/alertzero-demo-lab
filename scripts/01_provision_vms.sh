#!/usr/bin/env bash
# Alert Zero demo: provision multipass VMs, create Fleet policy, install Elastic Agent (+Defend).
# Idempotent: safe to re-run. Credentials and endpoints come from env.sh (../.env).
# Usage: ./01_provision_vms.sh          everything (VMs + provisioning + Fleet + agents)
#        ./01_provision_vms.sh hosts    only rewrites /etc/hosts on the 5 VMs with their current IPs (assigned by multipass DHCP)
#        source ./01_provision_vms.sh source   only loads the functions
# Resources: VM_MEM (default 2G) and VM_CPUS (2) for the 4 servers; ATTACKER_MEM (1G) for ext-host. About 9 GB of RAM in total.
#   Already created VMs are not resized: multipass stop <vm> && multipass set local.<vm>.memory=2G
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"
WORK="${WORK:-$HERE/.work}"; mkdir -p "$WORK"

# Serverless project: use the newest GA agent Fleet offers (GET /api/fleet/agents/available_versions).
# A 9.6.0-SNAPSHOT Endpoint fails on serverless (calls _xpack/_cluster/health -> HTTP 410). For a stateful snapshot cluster: AGENT_VERSION=9.6.0-SNAPSHOT.
AGENT_VERSION="${AGENT_VERSION:-9.5.7}"
# VM architecture = the Mac's (Apple Silicon -> arm64, Intel -> x86_64).
case "$(uname -m)" in arm64|aarch64) AGENT_ARCH=arm64 ;; *) AGENT_ARCH=x86_64 ;; esac
AGENT_TGZ="elastic-agent-${AGENT_VERSION}-linux-${AGENT_ARCH}.tar.gz"
# Snapshot builds are not on artifacts.elastic.co; generic snapshots path always serves the latest build.
case "$AGENT_VERSION" in
  *SNAPSHOT) AGENT_URL="${AGENT_URL:-https://snapshots.elastic.co/downloads/beats/elastic-agent/$AGENT_TGZ}" ;;
  *)         AGENT_URL="${AGENT_URL:-https://artifacts.elastic.co/downloads/beats/elastic-agent/$AGENT_TGZ}" ;;
esac
SNAP_DS_HOST="https://snapshots.elastic.co/downloads/"
POLICY_NAME="AlertZero Demo - Linux Servers"

VM_MEM="${VM_MEM:-2G}"; VM_CPUS="${VM_CPUS:-2}"; ATTACKER_MEM="${ATTACKER_MEM:-1G}"
# vm name | hostname | (unused: IPs are dynamic, see vm_ip) | cpus | mem | has_agent
VMS=(
  "az-dev-ws01|dev-ws01|-|$VM_CPUS|$VM_MEM|1"
  "az-ci-build01|ci-build01|-|$VM_CPUS|$VM_MEM|1"
  "az-db-prod01|db-prod01|-|$VM_CPUS|$VM_MEM|1"
  "az-web-prod01|web-prod01|-|$VM_CPUS|$VM_MEM|1"
  "az-attacker|ext-host|-|1|$ATTACKER_MEM|0"
)
fld() { echo "$1" | cut -d'|' -f"$2"; }
vmexec() { local vm=$1; shift; multipass exec "$vm" -- sudo bash -c "$*" </dev/null; }

# Current IP of a VM (given by multipass DHCP; it differs from one Mac to another).
vm_ip() { multipass info --format json "$1" 2>/dev/null | python3 -c "import sys,json;print(json.load(sys.stdin)['info']['$1']['ipv4'][0])" 2>/dev/null; }
hosts_block() {
  for v in "${VMS[@]}"; do echo "$(vm_ip "$(fld "$v" 1)") $(fld "$v" 2)"; done
}
# Rewrites the alertzero block of /etc/hosts on all VMs (idempotent). Called by demo_start after the VMs boot.
refresh_hosts() {
  local blk; blk=$(hosts_block)
  if echo "$blk" | grep -q '^ '; then echo "refresh_hosts: some VM has no IP (stopped?)"; echo "$blk"; return 1; fi
  { echo '# alertzero-hosts-begin'; echo "$blk"; echo '# alertzero-hosts-end'; } > "$WORK/hosts.alertzero"
  for v in "${VMS[@]}"; do
    ( vm=$(fld "$v" 1)
      multipass transfer "$WORK/hosts.alertzero" "$vm:/tmp/hosts.alertzero" </dev/null
      vmexec "$vm" "sed -i '/# alertzero-hosts-begin/,/# alertzero-hosts-end/d' /etc/hosts; cat /tmp/hosts.alertzero >> /etc/hosts; rm -f /tmp/hosts.alertzero; true" ) &
  done; wait
  echo "$blk"
}

# ---------- 0. ensure VMs ----------
ensure_vms() {
  for v in "${VMS[@]}"; do
    n=$(fld "$v" 1)
    if ! multipass info "$n" >/dev/null 2>&1; then
      multipass launch 24.04 -n "$n" -c "$(fld "$v" 4)" -m "$(fld "$v" 5)" -d 20G
    else
      multipass start "$n" >/dev/null 2>&1 || true
    fi
  done
  # wait until every VM accepts exec (right after boot ssh may say "No route to host")
  for v in "${VMS[@]}"; do
    for i in $(seq 1 30); do multipass exec "$(fld "$v" 1)" -- true >/dev/null 2>&1 && break; sleep 5; done
  done
}

# ---------- 1. base provisioning (per VM script) ----------
common_script() { # $1 hostname
  cat <<EOF
set -e
export DEBIAN_FRONTEND=noninteractive
hostnamectl set-hostname $1
sed -i '/# alertzero-hosts-begin/,/# alertzero-hosts-end/d' /etc/hosts
sed -i '/^127.0.1.1 /d' /etc/hosts
echo "127.0.1.1 $1" >> /etc/hosts
{ echo '# alertzero-hosts-begin'; cat <<'HOSTS'
$(hosts_block)
HOSTS
echo '# alertzero-hosts-end'; } >> /etc/hosts
apt-get update -qq
# 2 GB swap: the VMs have 2 GB of RAM and Elastic Agent + Defend + osquery + auditd are tight at peaks.
if [ ! -f /swapfile ]; then fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap -q /swapfile && echo '/swapfile none swap sw 0 0' >> /etc/fstab; fi
swapon /swapfile 2>/dev/null || true
EOF
}

role_script() { # $1 hostname
  case "$1" in
  dev-ws01) cat <<'EOF'
apt-get install -y -qq nodejs npm git python3
id mgarcia >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo mgarcia
echo 'mgarcia:Developer2026!' | chpasswd
EOF
  ;;
  ci-build01) cat <<'EOF'
apt-get install -y -qq git python3
id jenkins >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo jenkins
echo 'jenkins ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/jenkins; chmod 440 /etc/sudoers.d/jenkins
# optional, skipped if slow/fails
timeout 240 apt-get install -y -qq openjdk-17-jre-headless || echo "java skipped"
EOF
  ;;
  web-prod01) cat <<'EOF'
apt-get install -y -qq nginx openssh-server
id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash deploy
echo 'deploy:Summer2026!' | chpasswd
mkdir -p /etc/ssh/sshd_config.d
printf 'PasswordAuthentication yes\nKbdInteractiveAuthentication yes\nUsePAM yes\n' > /etc/ssh/sshd_config.d/00-alertzero.conf
systemctl restart ssh
mkdir -p /var/www/html
for i in $(seq 1 50); do echo "<html><body>dummy page $i $(head -c 16 /dev/urandom | base64)</body></html>" > /var/www/html/page_$i.html; done
systemctl enable --now nginx
EOF
  ;;
  db-prod01) cat <<'EOF'
apt-get install -y -qq postgresql
id dbadmin >/dev/null 2>&1 || useradd -m -s /bin/bash dbadmin
mkdir -p /srv/backups
for i in $(seq 1 60); do
  { echo "-- fake backup $i"; echo "CREATE TABLE t$i (id int, name text);"; for j in 1 2 3 4 5; do echo "INSERT INTO t$i VALUES ($j,'user_$RANDOM');"; done; } > /srv/backups/backup_$(printf %03d $i).sql
done
for i in $(seq 1 40); do
  { echo "id,name,email,balance"; for j in 1 2 3 4 5 6 7 8; do echo "$j,User$RANDOM,user$RANDOM@example.com,$((RANDOM%10000))"; done; } > /srv/backups/export_$(printf %03d $i).csv
done
chown -R dbadmin:dbadmin /srv/backups
systemctl enable --now postgresql
EOF
  ;;
  ext-host) cat <<'EOF'
apt-get install -y -qq python3 ncat netcat-openbsd sshpass
apt-get install -y -qq hydra || echo "hydra not available"
EOF
  ;;
  esac
}

provision_one() {
  local v=$1 vm host; vm=$(fld "$v" 1); host=$(fld "$v" 2)
  { common_script "$host"; role_script "$host"; } > "$WORK/prov_$host.sh"
  multipass transfer "$WORK/prov_$host.sh" "$vm:/tmp/prov.sh"
  vmexec "$vm" "bash /tmp/prov.sh" > "$WORK/prov_$host.log" 2>&1 \
    && echo "[$host] provisioned" || echo "[$host] FAILED (see $WORK/prov_$host.log)"
}

provision_all() {
  for v in "${VMS[@]}"; do provision_one "$v" & done; wait
}

# ---------- 2. Fleet: download source + policy + integrations ----------
fleet_setup() {
  # download source for snapshot artifacts (Defend endpoint artifact is fetched from here)
  DS_ID=$(kb GET /api/fleet/agent_download_sources | python3 -c "
import sys,json
for d in json.load(sys.stdin)['items']:
    if d['host']=='$SNAP_DS_HOST': print(d['id'])")
  if [ -z "$DS_ID" ] && [[ "$AGENT_VERSION" == *SNAPSHOT ]]; then
    DS_ID=$(kb POST /api/fleet/agent_download_sources -d "{\"name\":\"Elastic Snapshots\",\"host\":\"$SNAP_DS_HOST\",\"is_default\":false}" | python3 -c "import sys,json;print(json.load(sys.stdin)['item']['id'])")
  fi

  # GA agents use the default download source (artifacts.elastic.co)
  if [[ "$AGENT_VERSION" != *SNAPSHOT ]]; then
    DS_ID=$(kb GET /api/fleet/agent_download_sources | python3 -c "
import sys,json
print([d['id'] for d in json.load(sys.stdin)['items'] if d.get('is_default')][0])")
  fi
  POLICY_ID=$(kb GET '/api/fleet/agent_policies?perPage=100' | python3 -c "
import sys,json
for p in json.load(sys.stdin)['items']:
    if p['name']=='$POLICY_NAME': print(p['id'])")
  if [ -z "$POLICY_ID" ]; then
    POLICY_ID=$(kb POST '/api/fleet/agent_policies?sys_monitoring=false' -d "{\"name\":\"$POLICY_NAME\",\"namespace\":\"default\",\"description\":\"Alert Zero demo\",\"monitoring_enabled\":[\"logs\",\"metrics\"],\"download_source_id\":\"$DS_ID\"}" | python3 -c "import sys,json;print(json.load(sys.stdin)['item']['id'])")
  else
    kb PUT "/api/fleet/agent_policies/$POLICY_ID" -d "{\"name\":\"$POLICY_NAME\",\"namespace\":\"default\",\"monitoring_enabled\":[\"logs\",\"metrics\"],\"download_source_id\":\"$DS_ID\"}" >/dev/null
  fi
  echo "policy: $POLICY_ID  download_source: $DS_ID"
  export POLICY_ID
  python3 "$HERE/fleet_integrations.py" "$POLICY_ID"
}

# ---------- 3/4. agent install ----------
fetch_agent() {
  if [ ! -s "$WORK/$AGENT_TGZ" ]; then
    curl -fL -o "$WORK/$AGENT_TGZ" "$AGENT_URL"
  fi
}

enroll_token() {
  kb GET '/api/fleet/enrollment_api_keys?perPage=100' | python3 -c "
import sys,json
for k in json.load(sys.stdin)['items']:
    if k['policy_id']=='$POLICY_ID' and k.get('active'): print(k['api_key']); break"
}

install_agent_one() {
  local v=$1 vm host; vm=$(fld "$v" 1); host=$(fld "$v" 2)
  st=$(vmexec "$vm" "systemctl is-active elastic-agent || true" 2>&1)  # GOTCHA: multipass exec loops forever if the remote command exits non-zero here
  ver=$(vmexec "$vm" "elastic-agent version --binary-only 2>/dev/null | grep -o '[0-9][0-9.]*[0-9]\(-SNAPSHOT\)\?' | head -1; true" 2>&1)
  if [ "$st" = active ] && [ "$ver" != "$AGENT_VERSION" ]; then
    echo "[$host] installed agent $ver != $AGENT_VERSION -> reinstalling"
    vmexec "$vm" "elastic-agent uninstall --force >/dev/null 2>&1; true"; st=gone
  fi
  if [ "$st" = active ]; then
    # Installed: if this host is not online in the CURRENT Fleet (e.g. cluster changed), re-enroll it in place.
    if echo "$FLEET_HOSTS" | grep -qx "$host"; then echo "[$host] agent already installed and online"; return; fi
    vmexec "$vm" "elastic-agent enroll --url=$FLEET_URL --enrollment-token=$TOKEN --force || true" \
      > "$WORK/agent_$host.log" 2>&1 && echo "[$host] agent re-enrolled into $FLEET_URL (see $WORK/agent_$host.log)"
    return
  fi
  multipass transfer "$WORK/$AGENT_TGZ" "$vm:/tmp/$AGENT_TGZ"
  vmexec "$vm" "cd /tmp && rm -rf ea && mkdir ea && tar xzf $AGENT_TGZ -C ea --strip-components=1 && cd ea && ./elastic-agent install --url=$FLEET_URL --enrollment-token=$TOKEN --non-interactive --force" \
    > "$WORK/agent_$host.log" 2>&1 && echo "[$host] agent installed" || echo "[$host] agent install FAILED (see $WORK/agent_$host.log)"
  vmexec "$vm" "rm -rf /tmp/ea /tmp/$AGENT_TGZ"
}

install_agents() {
  fetch_agent
  TOKEN=$(enroll_token); export TOKEN
  FLEET_HOSTS=$(kb GET '/api/fleet/agents?perPage=100&showInactive=false' | python3 -c "
import sys,json
for a in json.load(sys.stdin).get('items',[]):
    if a.get('status') in ('online','updating','enrolling'): print(a['local_metadata']['host']['hostname'])"); export FLEET_HOSTS
  for v in "${VMS[@]}"; do [ "$(fld "$v" 6)" = 1 ] && install_agent_one "$v" & done; wait
}

main() {
  ensure_vms
  provision_all
  fleet_setup
  install_agents
}
case "${1:-}" in
  source) ;;
  hosts)  refresh_hosts ;;
  *)      main ;;
esac
