#!/bin/bash
set -u
FAIL=0
export HOME="$RUNNER_TEMP/oc-home"
export OPENCLAW_STATE_DIR="$RUNNER_TEMP/oc-state"
export OPENCLAW_CONFIG_PATH="$RUNNER_TEMP/oc-state/openclaw.json"
mkdir -p "$HOME" "$OPENCLAW_STATE_DIR"
TOKEN="proof-token-235873"
cat > "$OPENCLAW_CONFIG_PATH" <<EOF
{
  "gateway": { "mode": "local", "bind": "loopback", "port": 18789, "auth": { "mode": "token", "token": "$TOKEN" }, "tools": { "allow": ["exec"] } },
  "tools": { "allow": ["exec"], "exec": { "host": "gateway", "security": "allowlist", "ask": "on-miss" } },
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
  local label="$1" cmd="$2" expect="$3"
  echo "== CASE $label =="
  printf 'COMMAND %s\n' "$cmd"
  python3 - "$cmd" <<'PY' > "$RUNNER_TEMP/body.json"
import json,sys
print(json.dumps({"tool":"exec","args":{"command":sys.argv[1]},"sessionKey":"main"}))
PY
  local resp
  resp=$(curl -sS -m 60 -X POST http://127.0.0.1:18789/tools/invoke \
    -H "content-type: application/json" \
    -H "authorization: Bearer $TOKEN" \
    -H "x-openclaw-scopes: operator.write" \
    --data @"$RUNNER_TEMP/body.json")
  echo "$resp"
  if printf '%s' "$resp" | grep -q 'Tool not available'; then
    echo "ASSERT FAIL $label: exec tool not available"; FAIL=1; return
  fi
  if [ "$expect" = "ok" ]; then
    if printf '%s' "$resp" | grep -q '"ok":true' && printf '%s' "$resp" | grep -q 'one' && printf '%s' "$resp" | grep -q 'ok'; then
      echo "ASSERT PASS $label"
    else
      echo "ASSERT FAIL $label: expected ok:true with one/ok output"; FAIL=1
    fi
  else
    if printf '%s' "$resp" | grep -qiE 'approval|allowlist|denied|not approved|requiresExecApproval' && ! printf '%s' "$resp" | grep -q 'Darwin'; then
      echo "ASSERT PASS $label (approval required, no uname output)"
    else
      echo "ASSERT FAIL $label: expected approval-required with no uname output"; FAIL=1
    fi
  fi
}
invoke "and" $'echo one | cat | head\ntrue && echo ok' ok
invoke "or" $'echo one | cat | head\nfalse || echo ok' ok
invoke "bash-c" $'bash -c \'echo one | cat | head\ntrue && echo ok\'' ok
invoke "unapproved" $'echo one | cat | head\nuname && echo ok' approval
if [ "$FAIL" -ne 0 ]; then echo "PROOF FAIL"; exit 1; fi
echo "PROOF PASS"
