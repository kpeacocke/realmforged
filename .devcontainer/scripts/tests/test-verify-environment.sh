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

cat >"$STUBS/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "$#" -ne 7 || "$1 $2 $3 $4 $5 $6" != "auth status --no-refresh --json hosts --jq" ||
    "$7" != '[.hosts[][] | {state, tokenSource, scopes, refreshable}]' ]]; then
    echo "Unexpected GitHub CLI invocation" >>"$TEST_GH_UNSAFE_CALLS"
    exit 99
fi
echo "metadata-only status" >>"$TEST_GH_CALLS"
printf '%s\n' "${TEST_GH_STATUS:-[]}"
exit "${TEST_GH_EXIT:-0}"
EOF
chmod +x "$STUBS/gh"
touch "$FIXTURES/git-empty"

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
    "GIT_CONFIG=$FIXTURES/git-empty" "GIT_CONFIG_NOSYSTEM=1"
    "GIT_CONFIG_COUNT=0" "GIT_CONFIG_PARAMETERS="
    "GIT_ASKPASS=" "SSH_ASKPASS=" "VSCODE_GIT_IPC_HANDLE=" "REMOTE_CONTAINERS_IPC="
    "CI=false" "GITHUB_ACTIONS=false"
    "TEST_GH_STATUS=[]" "TEST_GH_EXIT=0"
    "TEST_GH_CALLS=$TMPDIR_ROOT/gh-calls"
    "TEST_GH_UNSAFE_CALLS=$TMPDIR_ROOT/gh-unsafe-calls"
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
    if [[ "$expected_output" == '!'* ]]; then
        if grep -Eq "${expected_output:1}" <<<"$output"; then
            echo "FAIL [$name]: output unexpectedly matched /${expected_output:1}/"
            ok=0
        fi
    elif ! grep -Eq "$expected_output" <<<"$output"; then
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

gh_calls_before=$(wc -l <"$TMPDIR_ROOT/gh-calls")
run_case "GitHub token environment does not imply OAuth" 1 \
    'authentication not probed and interactive OAuth not assumed' \
    GH_TOKEN=fake-value-for-test

TESTS_RUN=$((TESTS_RUN + 1))
if [[ "$(wc -l <"$TMPDIR_ROOT/gh-calls")" -ne "$gh_calls_before" ]]; then
    echo "FAIL [explicit token environment is not submitted to an authentication probe]"
    TESTS_FAILED=$((TESTS_FAILED + 1))
else
    echo "ok   [explicit token environment is not submitted to an authentication probe]"
fi

# Credential values must never appear in output.
TESTS_RUN=$((TESTS_RUN + 1))
output=$(env "${BASE_ENV[@]}" GH_TOKEN=fake-value-for-test bash "$VERIFY" 2>&1)
if grep -q 'fake-value-for-test' <<<"$output"; then
    echo "FAIL [credential value never printed]"
    TESTS_FAILED=$((TESTS_FAILED + 1))
else
    echo "ok   [credential value never printed]"
fi

cat >"$FIXTURES/git-reset" <<'EOF'
[credential]
    helper = !untrusted-helper-must-not-run
    helper =
EOF
run_case "empty helper resets inherited helpers" 0 \
    '\[PASS\] Configured Git credential helpers are inactive after empty resets' \
    "GIT_CONFIG=$FIXTURES/git-reset"

run_case "inactive helpers do not warn about sharing or plaintext storage" 0 \
    '!\[WARN\].*(Active Git credential helper|Git plaintext credential store)' \
    "GIT_CONFIG=$FIXTURES/git-reset"

cat >"$FIXTURES/git-active" <<'EOF'
[credential]
    helper = store
    helper =
    helper = !host-service-must-not-run
EOF
run_case "helper after reset is active" 0 \
    '\[WARN\] Active Git credential helper: credential sharing is possible' \
    "GIT_CONFIG=$FIXTURES/git-active"

cat >"$FIXTURES/git-store" <<'EOF'
[credential]
    helper = store --file /synthetic/credentials
EOF
run_case "persistent plaintext helper warns" 0 \
    '\[WARN\] Git plaintext credential store is active' \
    "GIT_CONFIG=$FIXTURES/git-store"

cat >"$FIXTURES/git-url-reset" <<'EOF'
[credential "https://example.invalid"]
    helper = store
[credential]
    helper =
EOF
run_case "global empty helper also resets URL-specific helpers" 0 \
    '\[PASS\] Configured Git credential helpers are inactive after empty resets' \
    "GIT_CONFIG=$FIXTURES/git-url-reset"

cat >"$FIXTURES/git-url-active" <<'EOF'
[credential]
    helper =
[credential "https://example.invalid"]
    helper = store
EOF
run_case "URL-specific active helper warns" 0 \
    '\[WARN\] Active Git credential helper' \
    "GIT_CONFIG=$FIXTURES/git-url-active"

printf '[credential\n' >"$FIXTURES/git-malformed"
run_case "helper inspection failure does not report absence" 0 \
    '\[WARN\] Could not inspect Git credential helpers \(inspection failure\)' \
    "GIT_CONFIG=$FIXTURES/git-malformed"

run_case "host credential service still warns after helper reset" 0 \
    '\[WARN\] Potentially accessible host credential services: VSCODE_GIT_IPC_HANDLE' \
    "GIT_CONFIG=$FIXTURES/git-reset" VSCODE_GIT_IPC_HANDLE=/synthetic/host.sock

run_case "GitHub CLI unauthenticated is explicit" 0 \
    '\[PASS\] GitHub CLI not authenticated'

OAUTH_STATUS='[{"state":"success","tokenSource":"keyring","refreshable":true,"scopes":"read:user"}]'
run_case "refreshable OAuth is distinguished without token access" 0 \
    '\[INFO\] GitHub CLI reports refreshable OAuth authentication; interactive login and human approval cannot be independently verified' \
    "TEST_GH_STATUS=$OAUTH_STATUS"

run_case "OAuth scope is not assumed repository-limited" 0 \
    '\[WARN\] GitHub CLI credential scope cannot be independently verified as repository-limited' \
    "TEST_GH_STATUS=$OAUTH_STATUS"

run_case "stored OAuth still requires persistence review" 0 \
    '\[WARN\] GitHub CLI stored credentials remain accessible' \
    "TEST_GH_STATUS=$OAUTH_STATUS"

run_case "broad OAuth scope warns" 0 \
    '\[WARN\] GitHub CLI reports broad account or write scopes' \
    'TEST_GH_STATUS=[{"state":"success","tokenSource":"keyring","scopes":"read:user, repo, workflow"}]'

run_case "plaintext GitHub CLI storage warns" 0 \
    '\[WARN\] GitHub CLI credentials persist in a plaintext configuration file' \
    'TEST_GH_STATUS=[{"state":"success","tokenSource":"/synthetic/hosts.yml"}]'

run_case "unproven authentication method is not labelled OAuth" 0 \
    '\[INFO\] GitHub CLI authentication method cannot be independently verified as interactive OAuth' \
    'TEST_GH_STATUS=[{"state":"success","tokenSource":"keyring"}]'

run_case "metadata-reported token environment fails" 1 \
    '\[FAIL\] GitHub CLI uses an explicit token environment variable' \
    'TEST_GH_STATUS=[{"state":"success","tokenSource":"GH_TOKEN"}]'

run_case "invalid stored authentication warns instead of passing" 0 \
    '\[WARN\] GitHub CLI credentials configured but authentication could not be verified' \
    'TEST_GH_STATUS=[{"state":"error","tokenSource":"keyring"}]'

run_case "GitHub CLI probe failure warns instead of passing" 0 \
    '\[WARN\] GitHub CLI authentication could not be inspected' \
    TEST_GH_EXIT=1

run_case "malformed GitHub CLI metadata warns" 0 \
    '\[WARN\] GitHub CLI authentication could not be inspected' \
    TEST_GH_STATUS=not-json

run_case "CI unauthenticated baseline passes" 0 \
    '\[PASS\] GitHub CLI not authenticated' CI=true

run_case "CI stored OAuth fails" 1 \
    '\[FAIL\] GitHub CLI credentials configured; CI baseline requires an unauthenticated environment' \
    CI=true "TEST_GH_STATUS=$OAUTH_STATUS"

run_case "GitHub Actions is CI even with CI flag unset" 1 \
    '\[FAIL\] GitHub CLI credentials configured; CI baseline requires an unauthenticated environment' \
    GITHUB_ACTIONS=true CI= "TEST_GH_STATUS=$OAUTH_STATUS"

run_case "CI invalid stored credentials fail" 1 \
    '\[FAIL\] GitHub CLI credentials configured; CI baseline requires an unauthenticated environment' \
    CI=true 'TEST_GH_STATUS=[{"state":"error","tokenSource":"keyring"}]'

run_case "CI token environment fails" 1 \
    '\[FAIL\] Credential environment variables detected: GITHUB_TOKEN' \
    CI=true GITHUB_TOKEN=synthetic-ci-value

run_case "CI active host helper fails" 1 \
    '\[FAIL\] Active Git credential helper:.*CI baseline requires an unauthenticated environment' \
    CI=true "GIT_CONFIG=$FIXTURES/git-active"

run_case "CI reset helper passes" 0 \
    '\[PASS\] Configured Git credential helpers are inactive after empty resets' \
    CI=true "GIT_CONFIG=$FIXTURES/git-reset"

run_case "CI host service exposure fails" 1 \
    '\[FAIL\] Potentially accessible host credential services:.*CI baseline requires an unauthenticated environment' \
    CI=true GIT_ASKPASS=/synthetic/askpass

run_case "CI authentication inspection failure fails closed" 1 \
    '\[FAIL\] GitHub CLI authentication could not be inspected.*CI baseline requires an unauthenticated environment' \
    CI=true TEST_GH_EXIT=1

run_case "CI helper inspection failure fails closed" 1 \
    '\[FAIL\] Could not inspect Git credential helpers.*CI baseline requires an unauthenticated environment' \
    CI=true "GIT_CONFIG=$FIXTURES/git-malformed"

TESTS_RUN=$((TESTS_RUN + 1))
if [[ -f "$TMPDIR_ROOT/gh-unsafe-calls" || ! -s "$TMPDIR_ROOT/gh-calls" ]]; then
    echo "FAIL [GitHub CLI only queried token-free metadata without refreshing]"
    TESTS_FAILED=$((TESTS_FAILED + 1))
else
    echo "ok   [GitHub CLI only queried token-free metadata without refreshing]"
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
        run_case "forwarded SSH agent permitted for local development" 0 \
            '\[INFO\] SSH agent socket available' \
            "SSH_AUTH_SOCK=$SOCK"
        run_case "forwarded SSH agent fails CI baseline" 1 \
            '\[FAIL\] SSH agent exposed; CI baseline requires an unauthenticated environment' \
            CI=true "SSH_AUTH_SOCK=$SOCK"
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
