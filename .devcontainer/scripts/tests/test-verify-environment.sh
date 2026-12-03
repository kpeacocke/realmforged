#!/usr/bin/env bash
#
# Automated tests for verify-environment.sh, including expected failure
# conditions. Uses the script's documented VERIFY_* test hooks; the
# hooks only change what is inspected, never how results are judged.

set -u

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
VERIFY="$SCRIPT_DIR/../verify-environment.sh"

TESTS_RUN=0
TESTS_FAILED=0

TMPDIR_ROOT=$(mktemp -d)
trap 'rm -rf "$TMPDIR_ROOT"' EXIT

# --- Fixtures ----------------------------------------------------------------

FIXTURES="$TMPDIR_ROOT/fixtures"
mkdir -p "$FIXTURES"

cat >"$FIXTURES/status-hardened" <<'EOF'
Name:	bash
Uid:	1000	1000	1000	1000
CapInh:	0000000000000000
CapPrm:	0000000000000000
CapEff:	0000000000000000
NoNewPrivs:	1
Seccomp:	2
EOF

cat >"$FIXTURES/status-capable" <<'EOF'
Name:	bash
Uid:	1000	1000	1000	1000
CapEff:	000001ffffffffff
NoNewPrivs:	0
Seccomp:	0
EOF

cat >"$FIXTURES/os-release-debian13" <<'EOF'
ID=debian
VERSION_ID="13"
EOF

cat >"$FIXTURES/os-release-other" <<'EOF'
ID=ubuntu
VERSION_ID="24.04"
EOF

cat >"$FIXTURES/lockfile.json" <<'EOF'
{
  "tools": [
    {
      "name": "faketool",
      "versionCommand": "faketool --version",
      "versionPattern": "faketool 1\\.2\\.3"
    }
  ]
}
EOF

# Stub executables so baseline tool checks pass in any test environment
# and lockfile version checks are controllable.
STUBS="$TMPDIR_ROOT/stubs"
mkdir -p "$STUBS"
for tool in bash git jq curl ssh shellcheck rg python3 yamllint make gh; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf '#!/bin/sh\nexit 0\n' >"$STUBS/$tool"
        chmod +x "$STUBS/$tool"
    fi
done
printf '#!/bin/sh\necho "faketool 1.2.3"\n' >"$STUBS/faketool"
chmod +x "$STUBS/faketool"

EMPTY_SSH="$TMPDIR_ROOT/empty-ssh"
mkdir -p "$EMPTY_SSH"

BASE_ENV=(
    "PATH=$STUBS:$PATH"
    "VERIFY_PROC_STATUS=$FIXTURES/status-hardened"
    "VERIFY_OS_RELEASE=$FIXTURES/os-release-debian13"
    "VERIFY_LOCKFILE=$FIXTURES/lockfile.json"
    "VERIFY_SSH_DIR=$EMPTY_SSH"
    "VERIFY_DOCKER_SOCKETS=$TMPDIR_ROOT/no-such.sock"
    "GH_TOKEN=" "GITHUB_TOKEN=" "GH_ENTERPRISE_TOKEN="
    "GITHUB_ENTERPRISE_TOKEN=" "NPM_TOKEN=" "NODE_AUTH_TOKEN="
    "AWS_ACCESS_KEY_ID=" "AWS_SECRET_ACCESS_KEY=" "AZURE_CLIENT_SECRET="
    "GOOGLE_APPLICATION_CREDENTIALS=" "SSH_AUTH_SOCK="
)

run_case() {
    # run_case <name> <expected-exit> <expected-output-regex> [env overrides...]
    local name="$1" expected_exit="$2" expected_output="$3"
    shift 3
    TESTS_RUN=$((TESTS_RUN + 1))

    local output rc
    output=$(env "${BASE_ENV[@]}" "$@" bash "$VERIFY" 2>&1)
    rc=$?

    local ok=1
    if [[ "$rc" -ne "$expected_exit" ]]; then
        echo "FAIL [$name]: exit $rc, expected $expected_exit"
        ok=0
    fi
    if ! grep -Eq "$expected_output" <<<"$output"; then
        echo "FAIL [$name]: output missing /$expected_output/"
        ok=0
    fi
    if [[ "$ok" -eq 1 ]]; then
        echo "ok   [$name]"
    else
        awk '{print "    | " $0}' <<<"$output"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

# --- Cases -------------------------------------------------------------------

run_case "hardened environment passes" 0 \
    '\[PASS\] Linux effective capabilities empty'

run_case "baseline success is explicitly not full assurance" 0 \
    'do not provide complete'

run_case "lockfile version match reported" 0 \
    '\[PASS\] faketool version matches lockfile'

run_case "credential env var fails" 1 \
    '\[FAIL\] Credential environment variables detected: GH_TOKEN' \
    GH_TOKEN=fake-value-for-test

# Credential values must never appear in output.
TESTS_RUN=$((TESTS_RUN + 1))
output=$(env "${BASE_ENV[@]}" GH_TOKEN=fake-value-for-test bash "$VERIFY" 2>&1)
if grep -q 'fake-value-for-test' <<<"$output"; then
    echo "FAIL [credential value never printed]"
    TESTS_FAILED=$((TESTS_FAILED + 1))
else
    echo "ok   [credential value never printed]"
fi

run_case "retained capabilities fail" 1 \
    '\[FAIL\] Effective capabilities detected' \
    "VERIFY_PROC_STATUS=$FIXTURES/status-capable"

run_case "unreadable proc status warns, does not pass" 0 \
    '\[WARN\].*inspection failure' \
    "VERIFY_PROC_STATUS=$TMPDIR_ROOT/does-not-exist"

run_case "unexpected operating system fails" 1 \
    '\[FAIL\] Unexpected operating system' \
    "VERIFY_OS_RELEASE=$FIXTURES/os-release-other"

run_case "missing lockfile warns" 0 \
    'upstream tool versions not verified' \
    "VERIFY_LOCKFILE=$TMPDIR_ROOT/missing-lockfile.json"

# Version mismatch: stub reports a different version than the lockfile pin.
MISMATCH_STUBS="$TMPDIR_ROOT/mismatch-stubs"
mkdir -p "$MISMATCH_STUBS"
printf '#!/bin/sh\necho "faketool 9.9.9"\n' >"$MISMATCH_STUBS/faketool"
chmod +x "$MISMATCH_STUBS/faketool"
run_case "lockfile version mismatch fails" 1 \
    '\[FAIL\] faketool version does not match lockfile pin' \
    "PATH=$MISMATCH_STUBS:$STUBS:$PATH"

# Missing pinned tool fails.
NO_FAKETOOL="$TMPDIR_ROOT/no-faketool"
mkdir -p "$NO_FAKETOOL"
for tool in bash git jq curl ssh shellcheck rg python3 yamllint make gh; do
    if [[ -x "$STUBS/$tool" ]]; then
        cp "$STUBS/$tool" "$NO_FAKETOOL/$tool"
    fi
done
run_case "missing pinned tool fails" 1 \
    '\[FAIL\] faketool missing' \
    "PATH=$NO_FAKETOOL:$PATH"

# Docker socket exposure: create a real Unix socket with ssh-agent.
if command -v ssh-agent >/dev/null 2>&1; then
    SOCK="$TMPDIR_ROOT/fake-docker.sock"
    agent_out=$(ssh-agent -a "$SOCK" 2>/dev/null)
    agent_pid=$(sed -n 's/.*SSH_AGENT_PID=\([0-9]*\).*/\1/p' <<<"$agent_out")
    if [[ -S "$SOCK" ]]; then
        run_case "docker socket exposure fails" 1 \
            '\[FAIL\] Docker socket exposed' \
            "VERIFY_DOCKER_SOCKETS=$SOCK"
    else
        echo "skip [docker socket exposure fails]: could not create socket"
    fi
    [[ -n "$agent_pid" ]] && kill "$agent_pid" 2>/dev/null
else
    echo "skip [docker socket exposure fails]: ssh-agent unavailable"
fi

# --- Summary -----------------------------------------------------------------

echo
echo "verify-environment tests: $TESTS_RUN run, $TESTS_FAILED failed"
[[ "$TESTS_FAILED" -eq 0 ]] || exit 1
