#!/usr/bin/env bash

set -euo pipefail

FAILED=0

pass() {
    printf '[PASS] %s\n' "$1"
}

fail() {
    printf '[FAIL] %s\n' "$1"
    FAILED=$((FAILED + 1))
}

info() {
    printf '[INFO] %s\n' "$1"
}

echo "======================================"
echo " Realmforged Environment Verification"
echo "======================================"

if [[ "$(id -u)" -ne 0 ]]; then
    pass "Non-root developer"
else
    fail "Running as root"
fi

if grep -Eq '^CapEff:[[:space:]]+0+$' /proc/self/status; then
    pass "Linux capabilities dropped"
else
    fail "Effective capabilities detected"
fi

if grep -Eq '^NoNewPrivs:[[:space:]]+1$' /proc/self/status; then
    pass "Privilege escalation disabled"
else
    fail "Privilege escalation not disabled"
fi

if grep -Eq '^Seccomp:[[:space:]]+2$' /proc/self/status; then
    pass "Seccomp filtering active"
else
    fail "Seccomp filtering not active"
fi

if [[ ! -S /var/run/docker.sock &&
      ! -S /run/docker.sock ]]; then
    pass "Default Docker sockets absent"
else
    fail "Docker socket exposed"
fi

if [[ -z "${GH_TOKEN:-}" &&
      -z "${GITHUB_TOKEN:-}" &&
      -z "${GH_ENTERPRISE_TOKEN:-}" &&
      -z "${GITHUB_ENTERPRISE_TOKEN:-}" ]]; then
    pass "No GitHub tokens in environment"
else
    fail "GitHub token environment variable detected"
fi

if [[ -d "$HOME/.ssh" ]] &&
   grep -rIlE \
     'BEGIN ((OPENSSH|RSA|EC|DSA|ENCRYPTED) )?PRIVATE KEY' \
     "$HOME/.ssh" 2>/dev/null | grep . >/dev/null; then
    fail "Private SSH key material detected"
else
    pass "No private keys detected in SSH directory"
fi

if [[ -n "${SSH_AUTH_SOCK:-}" &&
      -S "$SSH_AUTH_SOCK" ]]; then
    pass "SSH agent socket available"

    if ssh-add -l >/dev/null 2>&1; then
        pass "SSH identities available"
    else
        info "SSH agent has no available identities"
    fi
else
    info "SSH agent not connected"
fi

if git config --get-all credential.helper \
    2>/dev/null | grep . >/dev/null; then
    info "Git credential helper detected: review required"
else
    pass "No Git credential helper configured"
fi

if gh auth status >/dev/null 2>&1; then
    info "GitHub CLI authenticated: verify token scope"
else
    pass "GitHub CLI not authenticated"
fi

for tool in bash git gh jq curl ssh shellcheck rg; do
    if command -v "$tool" >/dev/null 2>&1; then
        pass "$tool available"
    else
        fail "$tool missing"
    fi
done

echo
info "Architecture: $(uname -m)"
info "User: $(id -un)"
info "$(git --version)"
info "$(gh --version | sed -n '1p')"

echo
echo "Failed checks: $FAILED"

if [[ "$FAILED" -ne 0 ]]; then
    echo "SECURITY VERIFICATION FAILED"
    exit 1
fi

echo "Baseline checks passed."
echo "Credential scope and host mounts require review."
