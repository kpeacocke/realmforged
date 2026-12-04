#!/usr/bin/env bash
#
# verify-environment.sh
#
# Baseline verification of the Realmforged development environment.
#
# Design notes:
# - Deliberately does NOT use `set -e` or `set -o pipefail`: every check
#   must run and record its own result; a failing probe must not abort
#   the remaining checks or race inside a pipeline.
# - Distinguishes genuine absence (FAIL/PASS) from inspection failure
#   (WARN) wherever a probe itself can fail.
# - Never prints credential material.
# - Baseline checks do not constitute complete security assurance.
#
# Test hooks (used by scripts/tests/test-verify-environment.sh; the
# defaults are the real system locations and remain secure):
#   VERIFY_PROC_STATUS   - path to a /proc/self/status-format file
#   VERIFY_LOCKFILE      - path to the toolchain lockfile
#   VERIFY_DOCKER_SOCKETS - whitespace-separated socket paths to probe
#   VERIFY_SSH_DIR       - SSH directory to scan for private keys
#   VERIFY_OS_RELEASE    - path to an os-release file

set -u

PROC_STATUS="${VERIFY_PROC_STATUS:-/proc/self/status}"
OS_RELEASE="${VERIFY_OS_RELEASE:-/etc/os-release}"
SSH_DIR="${VERIFY_SSH_DIR:-$HOME/.ssh}"
DOCKER_SOCKETS="${VERIFY_DOCKER_SOCKETS:-/var/run/docker.sock /run/docker.sock}"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
DEFAULT_LOCKFILE="$SCRIPT_DIR/../toolchain.lock.json"
if [[ ! -f "$DEFAULT_LOCKFILE" && -f /opt/realmforged/toolchain/toolchain.lock.json ]]; then
    DEFAULT_LOCKFILE=/opt/realmforged/toolchain/toolchain.lock.json
fi
LOCKFILE="${VERIFY_LOCKFILE:-$DEFAULT_LOCKFILE}"

PASS_COUNT=0
FAIL_COUNT=0
WARN_COUNT=0

pass() {
    printf '[PASS] %s\n' "$1"
    PASS_COUNT=$((PASS_COUNT + 1))
}

fail() {
    printf '[FAIL] %s\n' "$1"
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

warn() {
    printf '[WARN] %s\n' "$1"
    WARN_COUNT=$((WARN_COUNT + 1))
}

info() {
    printf '[INFO] %s\n' "$1"
}

IS_CI=0
if [[ "${GITHUB_ACTIONS:-false}" == "true" || \
    ( -n "${CI:-}" && "${CI:-}" != "false" && "${CI:-}" != "0" ) ]]; then
    IS_CI=1
fi

credential_warning() {
    if [[ "$IS_CI" -eq 1 ]]; then
        fail "$1; CI baseline requires an unauthenticated environment"
    else
        warn "$1"
    fi
}

echo "======================================"
echo " Realmforged Environment Verification"
echo "======================================"

# --- Operating system -------------------------------------------------------

if [[ -r "$OS_RELEASE" ]]; then
    # shellcheck source=/dev/null
    os_id=$(. "$OS_RELEASE" 2>/dev/null && printf '%s' "${ID:-}")
    # shellcheck source=/dev/null
    os_version=$(. "$OS_RELEASE" 2>/dev/null && printf '%s' "${VERSION_ID:-}")
    if [[ "$os_id" == "debian" && "$os_version" == "13" ]]; then
        pass "Operating system: Debian 13"
    else
        fail "Unexpected operating system: ${os_id:-unknown} ${os_version:-unknown}"
    fi
else
    warn "Could not inspect operating system ($OS_RELEASE unreadable)"
fi

# --- Architecture ------------------------------------------------------------

machine=$(uname -m 2>/dev/null)
case "$machine" in
x86_64 | aarch64)
    pass "Supported architecture: $machine"
    ;;
"")
    warn "Could not determine machine architecture"
    ;;
*)
    fail "Unsupported architecture: $machine"
    ;;
esac

# --- Non-root execution ------------------------------------------------------

uid=$(id -u 2>/dev/null)
if [[ -z "$uid" ]]; then
    warn "Could not determine current user ID"
elif [[ "$uid" -ne 0 ]]; then
    pass "Non-root developer (uid $uid)"
else
    fail "Running as root"
fi

# --- Process security attributes --------------------------------------------

if [[ -r "$PROC_STATUS" ]]; then
    cap_line=$(grep -E '^CapEff:' "$PROC_STATUS")
    if [[ -z "$cap_line" ]]; then
        warn "CapEff not present in $PROC_STATUS (inspection failure)"
    elif [[ "$cap_line" =~ ^CapEff:[[:space:]]+0+$ ]]; then
        pass "Linux effective capabilities empty"
    else
        fail "Effective capabilities detected (${cap_line#CapEff:})"
    fi

    nnp_line=$(grep -E '^NoNewPrivs:' "$PROC_STATUS")
    if [[ -z "$nnp_line" ]]; then
        warn "NoNewPrivs not present in $PROC_STATUS (inspection failure)"
    elif [[ "$nnp_line" =~ ^NoNewPrivs:[[:space:]]+1$ ]]; then
        pass "Privilege escalation disabled (NoNewPrivs)"
    else
        fail "Privilege escalation not disabled"
    fi

    seccomp_line=$(grep -E '^Seccomp:' "$PROC_STATUS")
    if [[ -z "$seccomp_line" ]]; then
        warn "Seccomp status not present in $PROC_STATUS (inspection failure)"
    elif [[ "$seccomp_line" =~ ^Seccomp:[[:space:]]+2$ ]]; then
        pass "Seccomp filtering active"
    else
        fail "Seccomp filtering not active"
    fi
else
    warn "Cannot read $PROC_STATUS: process attributes not verifiable (inspection failure)"
fi

# --- Docker socket absence ---------------------------------------------------

socket_found=""
for sock in $DOCKER_SOCKETS; do
    if [[ -S "$sock" ]]; then
        socket_found="$sock"
        break
    fi
done
if [[ -n "$socket_found" ]]; then
    fail "Docker socket exposed: $socket_found"
else
    pass "Default Docker sockets absent"
fi

# --- Credential exposure -----------------------------------------------------

token_vars=""
github_token_vars=""
for var in GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN \
    NPM_TOKEN NODE_AUTH_TOKEN AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY \
    AZURE_CLIENT_SECRET GOOGLE_APPLICATION_CREDENTIALS; do
    if [[ -n "${!var:-}" ]]; then
        token_vars="$token_vars $var"
        case "$var" in
        GH_TOKEN | GITHUB_TOKEN | GH_ENTERPRISE_TOKEN | GITHUB_ENTERPRISE_TOKEN)
            github_token_vars="$github_token_vars $var"
            ;;
        esac
    fi
done
if [[ -z "$token_vars" ]]; then
    pass "No credential environment variables detected"
else
    # Variable names only; values are never printed.
    fail "Credential environment variables detected:$token_vars"
fi

if [[ -d "$SSH_DIR" ]]; then
    key_files=$(grep -rIlE \
        'BEGIN ((OPENSSH|RSA|EC|DSA|ENCRYPTED) )?PRIVATE KEY' \
        "$SSH_DIR" 2>/dev/null)
    if [[ -n "$key_files" ]]; then
        fail "Private SSH key material detected in $SSH_DIR"
    else
        pass "No private keys detected in SSH directory"
    fi
else
    pass "No SSH directory present (no key material)"
fi

# --- Git configuration -------------------------------------------------------

if command -v git >/dev/null 2>&1; then
    # Preserve NUL-delimited values and the probe exit status, including empty resets.
    mapfile -d '' -t helper_entries < <(
        git config --null --get-regexp '^credential(\..*)?\.helper$' 2>/dev/null
        printf '%s\0' "$?"
    )
    helper_rc="${helper_entries[-1]}"
    unset 'helper_entries[-1]'
    if [[ "$helper_rc" != "0" && "$helper_rc" != "1" ]]; then
        credential_warning "Could not inspect Git credential helpers (inspection failure)"
    else
        declare -A helper_contexts=([credential.helper]=1)
        for entry in "${helper_entries[@]}"; do
            helper_contexts["${entry%%$'\n'*}"]=1
        done
        active_helpers=0
        persistent_helpers=0
        for context in "${!helper_contexts[@]}"; do
            context_active=0
            context_persistent=0
            for entry in "${helper_entries[@]}"; do
                key="${entry%%$'\n'*}"
                [[ "$key" == "credential.helper" || "$key" == "$context" ]] || continue
                helper="${entry#*$'\n'}"
                if [[ -z "$helper" ]]; then
                    context_active=0
                    context_persistent=0
                else
                    context_active=1
                    case "$helper" in
                    store | store\ * | */git-credential-store | */git-credential-store\ *)
                        context_persistent=1
                        ;;
                    esac
                fi
            done
            active_helpers=$((active_helpers + context_active))
            persistent_helpers=$((persistent_helpers + context_persistent))
        done
        if [[ "$active_helpers" -gt 0 ]]; then
            credential_warning "Active Git credential helper: credential sharing is possible; credential scope cannot be independently verified"
            if [[ "$persistent_helpers" -gt 0 ]]; then
                credential_warning "Git plaintext credential store is active (persistent credentials)"
            fi
        elif [[ "${#helper_entries[@]}" -gt 0 ]]; then
            pass "Configured Git credential helpers are inactive after empty resets"
        else
            pass "No Git credential helper configured"
        fi
        if [[ "${#helper_contexts[@]}" -gt 1 ]]; then
            info "URL-specific Git helper entries inspected; overlapping URL-pattern applicability cannot be independently verified"
        fi
    fi

    git_user=$(git config --get user.name 2>/dev/null)
    git_email=$(git config --get user.email 2>/dev/null)
    if [[ -n "$git_user" && -n "$git_email" ]]; then
        info "Git identity configured"
    else
        info "Git identity not fully configured (user.name/user.email)"
    fi

    sign_format=$(git config --get gpg.format 2>/dev/null)
    if [[ "$sign_format" == "ssh" ]]; then
        info "SSH commit signing configured"
    else
        info "SSH commit signing not configured in this clone"
    fi
else
    fail "git missing"
fi

host_credential_services=""
for var in GIT_ASKPASS SSH_ASKPASS VSCODE_GIT_IPC_HANDLE REMOTE_CONTAINERS_IPC; do
    if [[ -n "${!var:-}" ]]; then
        host_credential_services="$host_credential_services $var"
    fi
done
if [[ -n "$host_credential_services" ]]; then
    credential_warning "Potentially accessible host credential services:$host_credential_services (availability and scope require independent review)"
fi

# --- GitHub CLI authentication ----------------------------------------------

if command -v gh >/dev/null 2>&1; then
    if [[ -n "$github_token_vars" ]]; then
        info "GitHub CLI token environment variables detected:$github_token_vars; authentication not probed and interactive OAuth not assumed"
    else
        # The pinned gh omits tokens from JSON unless --show-token is requested.
        # Select only non-secret metadata; never refresh credentials during verification.
        gh_status=$(GH_DEBUG='' gh auth status --no-refresh --json hosts \
            --jq '[.hosts[][] | {state, tokenSource, scopes, refreshable}]' 2>/dev/null)
        gh_rc=$?
        if [[ "$gh_rc" -ne 0 ]] || ! jq -e '
        type == "array" and all(.[];
            (.state | type == "string") and
            (.tokenSource | type == "string") and
            (.scopes == null or (.scopes | type == "string")) and
            (.refreshable == null or (.refreshable | type == "boolean")))
        ' >/dev/null 2>&1 <<<"$gh_status"; then
            credential_warning "GitHub CLI authentication could not be inspected; not evidence of an unauthenticated environment (inspection failure)"
        elif [[ "$(jq 'length' <<<"$gh_status")" -eq 0 ]]; then
            pass "GitHub CLI not authenticated"
        else
            if [[ "$IS_CI" -eq 1 ]]; then
                fail "GitHub CLI credentials configured; CI baseline requires an unauthenticated environment"
            fi
            if jq -e 'any(.[]; .state == "success")' >/dev/null <<<"$gh_status"; then
                info "GitHub CLI authenticated"
            fi
            if jq -e 'any(.[]; .state != "success")' >/dev/null <<<"$gh_status"; then
                warn "GitHub CLI credentials configured but authentication could not be verified (invalid, expired or unavailable)"
            fi
            if jq -e 'any(.[]; .tokenSource | endswith("_TOKEN"))' >/dev/null <<<"$gh_status"; then
                fail "GitHub CLI uses an explicit token environment variable"
            fi
            if jq -e 'any(.[]; .refreshable == true)' >/dev/null <<<"$gh_status"; then
                info "GitHub CLI reports refreshable OAuth authentication; interactive login and human approval cannot be independently verified"
            else
                info "GitHub CLI authentication method cannot be independently verified as interactive OAuth"
            fi
            if jq -e 'any(.[]; .tokenSource | endswith("hosts.yml"))' >/dev/null <<<"$gh_status"; then
                warn "GitHub CLI credentials persist in a plaintext configuration file"
            fi
            if jq -e 'any(.[]; .tokenSource | endswith("_TOKEN") | not)' >/dev/null <<<"$gh_status"; then
                warn "GitHub CLI stored credentials remain accessible; persistence and expiry require independent review"
            fi
            if jq -e 'any(.[]; (.scopes // "") | split(",") |
            any(.[]; gsub("^\\s+|\\s+$"; "") |
                test("^(repo|public_repo|workflow|admin|write|delete|user|gist|project|codespace)([:_]|$)")))' \
                >/dev/null <<<"$gh_status"; then
                warn "GitHub CLI reports broad account or write scopes; human review required"
            fi
            warn "GitHub CLI credential scope cannot be independently verified as repository-limited; privileged operations require human approval"
        fi
    fi
else
    credential_warning "GitHub CLI unavailable: authentication cannot be inspected (inspection failure)"
fi

# --- SSH agent ---------------------------------------------------------------

if [[ -n "${SSH_AUTH_SOCK:-}" && -S "${SSH_AUTH_SOCK:-}" ]]; then
    if [[ "$IS_CI" -eq 1 ]]; then
        fail "SSH agent exposed; CI baseline requires an unauthenticated environment"
    fi
    info "SSH agent socket available (privileged resource: signing and authentication requests are possible from this environment)"
    if ssh-add -l >/dev/null 2>&1; then
        info "SSH agent reports identities"
    else
        info "SSH agent has no available identities"
    fi
else
    info "SSH agent not connected"
fi

# --- Tool availability and exact versions ------------------------------------

for tool in bash git jq curl ssh shellcheck rg python3 yamllint make; do
    if command -v "$tool" >/dev/null 2>&1; then
        pass "$tool available"
    else
        fail "$tool missing"
    fi
done

if [[ -f "$LOCKFILE" ]] && command -v jq >/dev/null 2>&1; then
    # Unit separator delimiter: @tsv would escape backslashes in the
    # version regex patterns.
    tool_specs=$(jq -r \
        '.tools[] | .name + "\u001f" + .versionCommand + "\u001f" + .versionPattern' \
        "$LOCKFILE" 2>/dev/null)
    if [[ -z "$tool_specs" ]]; then
        warn "Could not parse toolchain lockfile (inspection failure)"
    else
        while IFS=$'\x1f' read -r name version_cmd version_pattern; do
            [[ -n "$name" ]] || continue
            read -ra cmd_parts <<<"$version_cmd"
            if ! command -v "${cmd_parts[0]}" >/dev/null 2>&1; then
                fail "$name missing (expected from toolchain lockfile)"
                continue
            fi
            output=$("${cmd_parts[@]}" 2>&1)
            cmd_rc=$?
            if [[ $cmd_rc -ne 0 ]]; then
                warn "$name version command failed (inspection failure)"
            elif grep -Eq "$version_pattern" <<<"$output"; then
                pass "$name version matches lockfile"
            else
                fail "$name version does not match lockfile pin"
            fi
        done <<<"$tool_specs"
    fi
else
    warn "Toolchain lockfile not found at $LOCKFILE: upstream tool versions not verified (inspection failure)"
fi

# --- Summary -----------------------------------------------------------------

echo
info "Architecture: ${machine:-unknown}"
info "User: $(id -un 2>/dev/null || echo unknown)"
info "$(git --version 2>/dev/null || echo 'git unavailable')"

echo
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT  Warnings: $WARN_COUNT"

if [[ "$FAIL_COUNT" -ne 0 ]]; then
    echo "SECURITY VERIFICATION FAILED"
    exit 1
fi

if [[ "$WARN_COUNT" -ne 0 ]]; then
    echo "Baseline checks passed with warnings requiring review."
else
    echo "Baseline checks passed."
fi
echo "These are baseline checks only. They do not provide complete"
echo "security assurance. Credential scope, host mounts and forwarded"
echo "agents require independent review."
