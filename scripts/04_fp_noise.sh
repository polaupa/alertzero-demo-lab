#!/usr/bin/env bash
# False-positive noise: "acme-cfgmgmt", the IT team's configuration manager (Puppet/Ansible-pull style).
# Every 5 min, from cron and on all 4 hosts, it re-renders MANAGED files (atomic write tmp+mv, same content,
# "Managed by acme-cfgmgmt" header): cron.d, sudoers.d, the Ops team's authorized_keys and a systemd unit.
# It triggers generic rules (Cron Job Created/Modified, Sudoers File Activity, SSH Authorized Keys File Activity,
# Systemd Service Created...) -> Triage should close them as FP and Rule Tuning should propose exceptions.
# Usage: ./04_fp_noise.sh start | burst [N] | stop
set -uo pipefail
VMS="az-dev-ws01 az-ci-build01 az-web-prod01 az-db-prod01"
X() { local vm=$1; shift; multipass exec "$vm" -- sudo bash -c "$*"$'\n'true; }
INSTALL='rm -f /opt/acme-it/bin/config-agent.sh /etc/cron.d/acme-it-ops
mkdir -p /opt/acme-it/cfgmgmt/bin /opt/acme-it/cfgmgmt/state /var/log/acme-cfgmgmt
cat > /opt/acme-it/cfgmgmt/bin/acme-cfgmgmt <<"S"
#!/bin/bash
# acme-cfgmgmt agent v3.4.1 - ACME IT Operations configuration management (pull mode)
# Source of truth: git@git.acme.internal:itops/cfgmgmt-baseline.git (role: linux-base) - owner itops@acme.example
LOG=/var/log/acme-cfgmgmt/run.log; RUN=$(date +%Y%m%dT%H%M%S)
H="# Managed by acme-cfgmgmt (linux-base) - DO NOT EDIT - run $RUN"
put() { local dst=$1 mode=$2; local tmp; tmp=$(mktemp "$(dirname "$dst")/.acme-cfgmgmt.XXXXXX"); cat > "$tmp"; chmod "$mode" "$tmp"; mv -f "$tmp" "$dst"; echo "$RUN applied $dst" >> $LOG; }
put /etc/cron.d/acme-logrotate 644 <<C
$H
15 3 * * * root /usr/sbin/logrotate /etc/logrotate.conf
C
put /etc/sudoers.d/acme-itops 440 <<C
$H
%acme-itops ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart nginx, /usr/bin/systemctl restart postgresql, /usr/bin/journalctl
C
mkdir -p /root/.ssh && chmod 700 /root/.ssh; touch /root/.ssh/authorized_keys
{ grep -v "acme-itops-" /root/.ssh/authorized_keys; echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIITOPSbastion0000000000000000000000000000001 acme-itops-bastion01"; echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIITOPSbastion0000000000000000000000000000002 acme-itops-bastion02"; } | put /root/.ssh/authorized_keys 600
put /etc/systemd/system/acme-node-exporter.service 644 <<C
$H
[Unit]
Description=ACME node metrics exporter (managed)
[Service]
ExecStart=/bin/sleep infinity
[Install]
WantedBy=multi-user.target
C
systemctl daemon-reload
S
chmod 750 /opt/acme-it/cfgmgmt/bin/acme-cfgmgmt
cat > /opt/acme-it/bin/cis-audit.sh <<"S"
#!/bin/bash
# ACME IT Ops - CIS benchmark compliance sweep (ticket ITOPS-2291), results shipped to the GRC portal
find / -xdev -perm -4000 -type f 2>/dev/null > /var/log/acme-cis-suid.txt
awk -F: "(\$2==\"\"){print \$1}" /etc/shadow > /var/log/acme-cis-emptypw.txt
S
chmod 750 /opt/acme-it/bin/cis-audit.sh'
case "${1:-}" in
  start) for vm in $VMS; do X $vm "$INSTALL
cat > /etc/cron.d/acme-cfgmgmt <<C
# ACME IT Ops scheduled jobs
*/5 * * * * root /opt/acme-it/cfgmgmt/bin/acme-cfgmgmt
*/30 * * * * root /opt/acme-it/bin/cis-audit.sh
C
chmod 644 /etc/cron.d/acme-cfgmgmt" & done; wait; echo "acme-cfgmgmt scheduled on: $VMS";;
  burst) n=${2:-3}; for vm in $VMS; do X $vm "$INSTALL; for i in \$(seq 1 $n); do /opt/acme-it/cfgmgmt/bin/acme-cfgmgmt; sleep 30; done; /opt/acme-it/bin/cis-audit.sh" & done; wait; echo "burst x$n done";;
  stop) for vm in $VMS; do X $vm 'rm -f /etc/cron.d/acme-cfgmgmt /etc/cron.d/acme-it-ops' & done; wait; echo "cron removed";;
  *) echo "usage: $0 start|burst [N]|stop"; exit 1;;
esac
