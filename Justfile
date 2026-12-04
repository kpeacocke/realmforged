# Realmforged developer task automation.
#
# The same entry points run locally and in CI. Every recipe returns a
# non-zero exit code when a mandatory check fails. See
# docs/toolchain-maintenance.md for task documentation.

set shell := ["bash", "-euo", "pipefail", "-c"]

# List available recipes.
default:
    @just --list

# Verify the development environment baseline (security attributes,
# credential exposure, pinned tool versions).
doctor:
    bash .devcontainer/scripts/verify-environment.sh

# Print the exact versions of system and toolchain-pinned tools.
versions:
    @echo "--- Distribution tools ---"
    @bash --version | head -1
    @git --version
    @ssh -V 2>&1
    @curl --version | head -1
    @jq --version
    @rg --version | head -1
    @shellcheck --version | sed -n 's/^version: /shellcheck /p'
    @python3 --version
    @yamllint --version
    @make --version | head -1
    @openssl version
    @echo "--- Toolchain lockfile tools ---"
    @jq -r '.tools[] | .versionCommand' .devcontainer/toolchain.lock.json | \
        while read -r cmd; do $cmd 2>&1 | head -1; done

# Validate the toolchain lockfile against its JSON Schema and
# structural rules without installing anything.
toolchain-validate:
    bash .devcontainer/scripts/install-toolchain.sh --validate-only

# Propose a toolchain update for maintainer review (never auto-applies).
toolchain-update-proposal:
    bash .devcontainer/scripts/update-toolchain.sh

# Lint shell scripts, workflows, YAML, Markdown and formatting.
lint: lint-shell lint-workflows lint-yaml lint-markdown lint-format

lint-shell:
    git ls-files '*.sh' | xargs --no-run-if-empty shellcheck

lint-workflows:
    bash .devcontainer/scripts/verify-scanner-config.sh
    actionlint
    zizmor --no-progress .github/workflows/

lint-yaml:
    yamllint --strict .

lint-markdown:
    pnpm exec markdownlint-cli2 "**/*.md"

lint-format:
    pnpm exec prettier --check .

# Apply formatting fixes.
fmt:
    pnpm exec prettier --write .

# Policy validation with Conftest (OPA/Rego).
policy:
    conftest test --policy security/policies/rego/workflows .github/workflows/
    conftest test --policy security/policies/rego/devcontainer .devcontainer/devcontainer.json
    conftest test --policy security/policies/rego/dockerfile --parser dockerfile .devcontainer/Dockerfile

# Security scanning: secrets, vulnerable dependencies, filesystem CVEs.
security: security-secrets security-deps security-fs

security-secrets:
    gitleaks git --no-banner --redact .

security-deps:
    osv-scanner scan source --recursive .

security-fs:
    trivy filesystem --config trivy.yaml --exit-code 1 --severity CRITICAL,HIGH \
        --skip-dirs node_modules --quiet .

# Run automated tests for repository scripts.
test:
    bash .devcontainer/scripts/tests/test-install-toolchain.sh
    bash .devcontainer/scripts/tests/test-verify-environment.sh

# Full validation: everything CI treats as mandatory that can run
# without Docker. Image builds run in CI or on the host.
validate: toolchain-validate lint policy test security doctor
    @echo "All validation checks passed."
