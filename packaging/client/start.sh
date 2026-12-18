#!/bin/bash
# Test client entrypoint: update PkgHive from the private repo, run the node and the dashboard,
# and show both logs. No systemd in a container, so the services are started by hand here.
# PID 1 ignores signals it has no handler for: stop everything we started when asked to stop
trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT
LOG=/var/log
touch $LOG/pkghive-node.log $LOG/pkghive-dashboard.log
echo "[client] updating PkgHive from the private repo"
dnf upgrade --refresh -y 'pkghive*' || echo "[client] could not reach the repository from inside this container; running the packages baked into the image ($(rpm -q pkghive-core))"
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
STATE_DIRECTORY=/var/lib/pkghive PKGHIVE_DASHBOARD_NAME="dashboard on ${HOSTNAME:-client}" \
PKGHIVE_CORE_TOKEN_FILE=/etc/pkghive/control-token PHX_SERVER=true RELEASE_DISTRIBUTION=none \
    RELEASE_TMP=/tmp HOME=/tmp \
    /usr/lib/pkghive-dashboard/bin/pkghive_dashboard start >> $LOG/pkghive-dashboard.log 2>&1 &

# ---- say what is up, and whether everything is good to go ------------------------------------------------------
summary() {
    local st="" up=0 code
    for _ in $(seq 1 60); do st=$(curl -sk --max-time 3 https://127.0.0.1:5000/status) && [ -n "$st" ] && break; st=""; sleep 1; done
    for _ in $(seq 1 90); do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:4000/) && [ "$code" -ge 200 ] && [ "$code" -lt 500 ] && { up=1; break; }
        sleep 1
    done
    echo "[client] ================ startup summary ================"
    echo "[client] packages     $(rpm -q pkghive-core pkghive-plugin-dashboard 2>&1 | tr '\n' ' ')"
    if [ -n "$st" ]; then
        python3 - "$st" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
tls = s.get("tls", {})
print(f"[client] node         {s['name']} on :{s['port']}  ({'TLS, fingerprint ' + tls['fingerprint'][:16] + '…' if tls.get('enabled') else 'NO TLS'})")
print(f"[client] serving      {s['cache']['packages']} cached packages to peers; sharing {'on' if s['sharing']['serve'] else 'off'}, using peers {'on' if s['sharing']['use_peers'] else 'off'}")
print(f"[client] warming      {'on, ' + s['warming']['schedule'] if s['warming']['enabled'] else 'off'}")
print(f"[client] access       {s.get('access', {}).get('pending', 0)} request(s) waiting")
PY
    fi
    if [ "$up" = 1 ]; then
        echo "[client] dashboard    ${PHX_SCHEME:-http}://${PHX_HOST:-localhost}$([ "${PHX_URL_PORT:-}" = 443 ] || [ "${PHX_URL_PORT:-}" = 80 ] || [ -z "${PHX_URL_PORT:-}" ] || echo ":$PHX_URL_PORT")  (listening on :4000 inside the container)"
    fi
    echo "[client] dashboard key $(pkghive access 2>/dev/null | sed -n '/^Allowed/,$p' | tr -s ' ' | tr '\n' ' ')"
    if [ -n "$st" ] && [ "$up" = 1 ]; then
        echo "[client] READY: node and dashboard answer. Add a route to this unit (port 4000) on the reverse proxy to reach the dashboard."
    else
        echo "[client] NOT READY: $([ -z "$st" ] && echo 'the node did not answer on :5000. ')$([ "$up" = 1 ] || echo 'the dashboard did not answer on :4000. ')See the logs below."
    fi
    echo "[client] ================================================="
}

(summary) &
# tail is the foreground process; forward the stop signal so the container stops at once instead of after a kill
tail -F $LOG/pkghive-node.log $LOG/pkghive-dashboard.log &
wait
