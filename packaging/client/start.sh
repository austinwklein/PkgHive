#!/bin/bash
# Test client entrypoint: update PkgHive from the private repo, run the node and the dashboard,
# and show both logs. No systemd in a container, so the services are started by hand here.
LOG=/var/log
touch $LOG/pkghive-node.log $LOG/pkghive-dashboard.log
echo "[client] updating PkgHive from the private repo"
dnf upgrade --refresh -y 'pkghive*' || echo "[client] upgrade failed, continuing with what is installed"

pkghive serve >> $LOG/pkghive-node.log 2>&1 &
sleep 6
set -a; . /etc/pkghive/dashboard.env; set +a
PKGHIVE_CORE_URL=${PKGHIVE_CORE_URL:-http://127.0.0.1:5000} PHX_SERVER=true RELEASE_DISTRIBUTION=none \
    RELEASE_TMP=/tmp HOME=/tmp \
    /usr/lib/pkghive-dashboard/bin/pkghive_dashboard start >> $LOG/pkghive-dashboard.log 2>&1 &
echo "[client] node on :5000, dashboard on :4000 (published as 4001). Logs follow."
exec tail -F $LOG/pkghive-node.log $LOG/pkghive-dashboard.log
