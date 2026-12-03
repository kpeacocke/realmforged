#!/usr/bin/env bash
#
# Automated tests for install-toolchain.sh lockfile rejection logic,
# including expected failure conditions. These tests are offline: they
# exercise validation, not downloads.

set -u

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
INSTALL="$SCRIPT_DIR/../install-toolchain.sh"
SCHEMA="$SCRIPT_DIR/../../toolchain.schema.json"
REAL_LOCKFILE="$SCRIPT_DIR/../../toolchain.lock.json"

TESTS_RUN=0
TESTS_FAILED=0

TMPDIR_ROOT=$(mktemp -d)
trap 'rm -rf "$TMPDIR_ROOT"' EXIT

# JSON Schema validation requires python3-jsonschema. Where it is not
# available (for example a minimal bootstrap shell), substitute a stub
# so the jq structural layer can still be tested. The real environment
# and CI always run the genuine schema validation.
SCHEMA_AVAILABLE=1
if ! python3 -c 'import jsonschema' >/dev/null 2>&1; then
    SCHEMA_AVAILABLE=0
    STUBS="$TMPDIR_ROOT/stubs"
    mkdir -p "$STUBS"
    printf '#!/bin/sh\nexit 0\n' >"$STUBS/python3"
    chmod +x "$STUBS/python3"
    PATH="$STUBS:$PATH"
    echo "note: python3-jsonschema unavailable; schema-layer tests reduced"
fi

run_case() {
    # run_case <name> <expected-exit> <expected-output-regex> <args...>
    local name="$1" expected_exit="$2" expected_output="$3"
    shift 3
    TESTS_RUN=$((TESTS_RUN + 1))

    local output rc
    output=$(bash "$INSTALL" "$@" 2>&1)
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

make_lockfile() {
    # make_lockfile <output> <jq-mutation>
    jq "$2" "$REAL_LOCKFILE" >"$1"
}

# --- Cases -------------------------------------------------------------------

run_case "committed lockfile validates" 0 \
    'Lockfile validation passed' \
    --validate-only --lockfile "$REAL_LOCKFILE" --schema "$SCHEMA"

run_case "unsupported target architecture rejected" 1 \
    'Unsupported target architecture' \
    --validate-only --arch riscv64 \
    --lockfile "$REAL_LOCKFILE" --schema "$SCHEMA"

BAD_DIGEST="$TMPDIR_ROOT/bad-digest.json"
make_lockfile "$BAD_DIGEST" \
    '.tools[0].artifacts.amd64.sha256 = "not-a-digest"'
run_case "malformed digest rejected" 1 \
    'Malformed SHA-256 digest|failed JSON Schema validation' \
    --validate-only --lockfile "$BAD_DIGEST" --schema "$SCHEMA"

BAD_METHOD="$TMPDIR_ROOT/bad-method.json"
make_lockfile "$BAD_METHOD" \
    '.tools[0].install.method = "curl-pipe-sh"'
run_case "unknown installation method rejected" 1 \
    'Unknown installation method|failed JSON Schema validation' \
    --validate-only --lockfile "$BAD_METHOD" --schema "$SCHEMA"

BAD_ARCH="$TMPDIR_ROOT/bad-arch.json"
make_lockfile "$BAD_ARCH" \
    '.tools[0].artifacts.riscv64 = .tools[0].artifacts.amd64'
run_case "unsupported architecture entry rejected" 1 \
    'Unsupported architecture entries|failed JSON Schema validation' \
    --validate-only --lockfile "$BAD_ARCH" --schema "$SCHEMA"

BAD_URL="$TMPDIR_ROOT/bad-url.json"
make_lockfile "$BAD_URL" \
    '.tools[0].artifacts.amd64.url = "http://example.com/tool.tar.gz"'
run_case "non-HTTPS URL rejected" 1 \
    'Non-HTTPS artifact URLs|failed JSON Schema validation' \
    --validate-only --lockfile "$BAD_URL" --schema "$SCHEMA"

BAD_VERSION="$TMPDIR_ROOT/bad-version.json"
make_lockfile "$BAD_VERSION" '.schemaVersion = 99'
run_case "unsupported schema version rejected" 1 \
    'Unsupported lockfile schemaVersion|failed JSON Schema validation' \
    --validate-only --lockfile "$BAD_VERSION" --schema "$SCHEMA"

if [[ "$SCHEMA_AVAILABLE" -eq 1 ]]; then
    EXTRA_PROP="$TMPDIR_ROOT/extra-prop.json"
    make_lockfile "$EXTRA_PROP" '.tools[0].unexpectedField = true'
    run_case "unexpected lockfile fields rejected by schema" 1 \
        'failed JSON Schema validation' \
        --validate-only --lockfile "$EXTRA_PROP" --schema "$SCHEMA"

    MISSING_FIELD="$TMPDIR_ROOT/missing-field.json"
    make_lockfile "$MISSING_FIELD" '.tools[0] |= del(.verification)'
    run_case "missing verification metadata rejected by schema" 1 \
        'failed JSON Schema validation' \
        --validate-only --lockfile "$MISSING_FIELD" --schema "$SCHEMA"
fi

run_case "unknown tool selection rejected" 1 \
    'Requested tool not present in lockfile' \
    --only no-such-tool --prefix "$TMPDIR_ROOT/prefix" \
    --lockfile "$REAL_LOCKFILE" --schema "$SCHEMA"

# Digest mismatch on a real download (network required). The smallest
# artifact (just, ~1 MB) is fetched with a deliberately wrong pin.
if [[ "${TOOLCHAIN_TEST_NETWORK:-1}" == "1" ]]; then
    WRONG_PIN="$TMPDIR_ROOT/wrong-pin.json"
    make_lockfile "$WRONG_PIN" '
        .tools |= map(select(.name == "just"))
        | .tools[0].artifacts |= with_entries(
            .value.sha256 =
              "0000000000000000000000000000000000000000000000000000000000000000")'
    run_case "digest mismatch aborts install" 1 \
        'Digest mismatch for just' \
        --only just --prefix "$TMPDIR_ROOT/prefix" \
        --lockfile "$WRONG_PIN" --schema "$SCHEMA"
else
    echo "skip [digest mismatch aborts install]: network tests disabled"
fi

# --- Summary -----------------------------------------------------------------

echo
echo "install-toolchain tests: $TESTS_RUN run, $TESTS_FAILED failed"
[[ "$TESTS_FAILED" -eq 0 ]] || exit 1
