#!/bin/bash
# Test client entrypoint: update PkgHive from the private repo, run the node and the dashboard,
# and show both logs. No systemd in a container, so the services are started by hand here.
LOG=/var/log
touch $LOG/pkghive-node.log $LOG/pkghive-dashboard.log
echo "[client] updating PkgHive from the private repo"
dnf upgrade --refresh -y 'pkghive*' || echo "[client] upgrade failed, continuing with what is installed"
[ -s /etc/pkghive/control-token ] || (umask 077; openssl rand -hex 32 > /etc/pkghive/control-token)

pkghive serve >> $LOG/pkghive-node.log 2>&1 &
# the node makes its certificate on first start; the dashboard pins it
for _ in $(seq 1 30); do [ -s /var/lib/pkghive/tls/cert.pem ] && break; sleep 1; done
# a name given by the container (PHX_*) wins over the defaults in dashboard.env
KEEP_HOST=$PHX_HOST; KEEP_SCHEME=$PHX_SCHEME; KEEP_PORT=$PHX_URL_PORT
set -a; . /etc/pkghive/dashboard.env; set +a
[ -z "$KEEP_HOST" ] || export PHX_HOST=$KEEP_HOST
[ -z "$KEEP_SCHEME" ] || export PHX_SCHEME=$KEEP_SCHEME
[ -z "$KEEP_PORT" ] || export PHX_URL_PORT=$KEEP_PORT
# this container always talks to its own node over TLS, whatever an older dashboard.env says
export PKGHIVE_CORE_URL=https://127.0.0.1:5000 PKGHIVE_CORE_CERT=/var/lib/pkghive/tls/cert.pem
# systemd would pass the token as a credential; here it is read straight from the file
STATE_DIRECTORY=/var/lib/pkghive PKGHIVE_DASHBOARD_NAME="dashboard on $(hostname)" \
PKGHIVE_CORE_TOKEN_FILE=/etc/pkghive/control-token PHX_SERVER=true RELEASE_DISTRIBUTION=none \
    RELEASE_TMP=/tmp HOME=/tmp \
    /usr/lib/pkghive-dashboard/bin/pkghive_dashboard start >> $LOG/pkghive-dashboard.log 2>&1 &
echo "[client] node on :5000 (TLS), dashboard on :4000 (published as 4001). Logs follow."
exec tail -F $LOG/pkghive-node.log $LOG/pkghive-dashboard.log
