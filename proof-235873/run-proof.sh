#!/bin/bash
set -u
export HOME="$RUNNER_TEMP/oc-home"
export OPENCLAW_STATE_DIR="$RUNNER_TEMP/oc-state"
export OPENCLAW_CONFIG_PATH="$RUNNER_TEMP/oc-state/openclaw.json"
mkdir -p "$HOME" "$OPENCLAW_STATE_DIR"
TOKEN="proof-token-235873"
cat > "$OPENCLAW_CONFIG_PATH" <<EOF
{
  "gateway": { "mode": "local", "bind": "loopback", "port": 18789, "auth": { "mode": "token", "token": "$TOKEN" } },
  "tools": { "exec": { "host": "gateway", "security": "allowlist", "ask": "on-miss" } },
  "agents": { "defaults": { "workspace": "$RUNNER_TEMP/oc-workspace" } }
}
EOF
mkdir -p "$RUNNER_TEMP/oc-workspace"
cat > "$OPENCLAW_STATE_DIR/exec-approvals.json" <<'EOF'
{
  "version": 1,
  "defaults": { "security": "allowlist", "ask": "on-miss", "askFallback": "deny" },
  "agents": {
    "main": {
      "security": "allowlist", "ask": "on-miss", "askFallback": "deny",
      "allowlist": [
        { "pattern": "/bin/echo" }, { "pattern": "/bin/cat" },
        { "pattern": "/usr/bin/head" }, { "pattern": "/usr/bin/true" },
        { "pattern": "/usr/bin/false" }, { "pattern": "/bin/bash" },
        { "pattern": "/bin/sh" }
      ]
    }
  }
}
EOF
echo "== versions =="; uname -a; node --version; sw_vers
node openclaw.mjs gateway run --port 18789 --token "$TOKEN" > "$RUNNER_TEMP/gateway.log" 2>&1 &
GW=$!
trap 'kill $GW 2>/dev/null; echo "== gateway log tail =="; tail -50 "$RUNNER_TEMP/gateway.log"' EXIT
for i in $(seq 1 60); do
  curl -sf -o /dev/null http://127.0.0.1:18789/health && break
  sleep 2
done
invoke() {
  local label="$1" cmd="$2"
  echo "== CASE $label =="
  printf 'COMMAND %s\n' "$cmd"
  python3 - "$cmd" <<'PY' > "$RUNNER_TEMP/body.json"
import json,sys
print(json.dumps({"tool":"exec","args":{"command":sys.argv[1]},"sessionKey":"main"}))
PY
  curl -sS -m 60 -X POST http://127.0.0.1:18789/tools/invoke \
    -H "content-type: application/json" \
    -H "authorization: Bearer $TOKEN" \
    -H "x-openclaw-scopes: operator.write" \
    --data @"$RUNNER_TEMP/body.json"; echo
}
invoke "and" $'echo one | cat | head\ntrue && echo ok'
invoke "or" $'echo one | cat | head\nfalse || echo ok'
invoke "bash-c" $'bash -c \'echo one | cat | head\ntrue && echo ok\''
invoke "unapproved" $'echo one | cat | head\nuname && echo ok'
