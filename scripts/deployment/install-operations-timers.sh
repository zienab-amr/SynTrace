#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$(id -u)" == 0 ]] || { echo "Run with sudo."; exit 1; }
[[ -d /home/ubuntu/projects/SynTrace/scripts/deployment ]] || exit 1
install -d -m 0750 -o root -g root /etc/syntrace
for file in monitor.env backup.env; do
    if [[ ! -e "/etc/syntrace/$file" ]]; then
        install -m 0600 -o root -g root /dev/null "/etc/syntrace/$file"
    fi
done
cat >/etc/systemd/system/syntrace-health.service <<'EOF'
[Unit]
Description=SynTrace staging health monitoring
After=docker.service
[Service]
Type=oneshot
User=ubuntu
Environment=HOME=/home/ubuntu
EnvironmentFile=-/etc/syntrace/monitor.env
WorkingDirectory=/home/ubuntu/projects/SynTrace
ExecStart=/bin/bash /home/ubuntu/projects/SynTrace/scripts/deployment/monitor-health.sh
TimeoutStartSec=120
EOF
cat >/etc/systemd/system/syntrace-health.timer <<'EOF'
[Unit]
Description=SynTrace periodic health monitoring
[Timer]
OnBootSec=3min
OnUnitInactiveSec=5min
[Install]
WantedBy=timers.target
EOF
cat >/etc/systemd/system/syntrace-backup.service <<'EOF'
[Unit]
Description=SynTrace encrypted off-host backup (maintenance window)
After=docker.service
[Service]
Type=oneshot
User=ubuntu
Environment=HOME=/home/ubuntu
EnvironmentFile=/etc/syntrace/backup.env
WorkingDirectory=/home/ubuntu/projects/SynTrace
ExecStart=/bin/bash /home/ubuntu/projects/SynTrace/scripts/deployment/backup-recovery.sh --execute
TimeoutStartSec=2h
EOF
cat >/etc/systemd/system/syntrace-backup.timer <<'EOF'
[Unit]
Description=SynTrace daily encrypted backup
[Timer]
OnCalendar=*-*-* 04:00:00 Africa/Cairo
Persistent=false
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now syntrace-health.timer
echo "Health timer enabled. Backup timer installed but NOT enabled."
echo "Configure /etc/syntrace/backup.env and test an isolated backup/restore before enabling it."
