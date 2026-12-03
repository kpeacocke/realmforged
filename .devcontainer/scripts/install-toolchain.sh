#!/usr/bin/env bash
#
# install-toolchain.sh
#
# Installs the independently downloaded development tools defined in
# .devcontainer/toolchain.lock.json after verifying the lockfile against
# its JSON Schema and every artifact against its pinned SHA-256 digest.
#
# The lockfile is the source of truth. This script never resolves
# versions or digests on its own and fails closed on any mismatch.
#
# Usage:
#   install-toolchain.sh [--arch amd64|arm64] [--prefix DIR] [--only a,b]
#                        [--lockfile FILE] [--schema FILE] [--validate-only]
#
# Requires: bash, curl, jq, tar, sha256sum, python3 with python3-jsonschema.

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)

LOCKFILE="${SCRIPT_DIR}/../toolchain.lock.json"
SCHEMA="${SCRIPT_DIR}/../toolchain.schema.json"
PREFIX="/usr/local"
ARCH=""
ONLY=""
VALIDATE_ONLY=0

log() { printf '[toolchain] %s\n' "$*"; }
die() {
    printf '[toolchain] ERROR: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
    --arch)
        ARCH="$2"
        shift 2
        ;;
    --prefix)
        PREFIX="$2"
        shift 2
        ;;
    --only)
        ONLY="$2"
        shift 2
        ;;
    --lockfile)
        LOCKFILE="$2"
        shift 2
        ;;
    --schema)
        SCHEMA="$2"
        shift 2
        ;;
    --validate-only)
        VALIDATE_ONLY=1
        shift
        ;;
    *)
        die "Unknown argument: $1"
        ;;
    esac
done

[[ -f "$LOCKFILE" ]] || die "Lockfile not found: $LOCKFILE"
[[ -f "$SCHEMA" ]] || die "Schema not found: $SCHEMA"

for cmd in curl jq tar sha256sum python3; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command missing: $cmd"
done

if [[ -z "$ARCH" ]]; then
    case "$(uname -m)" in
    x86_64) ARCH="amd64" ;;
    aarch64 | arm64) ARCH="arm64" ;;
    *) die "Unsupported machine architecture: $(uname -m)" ;;
    esac
fi

case "$ARCH" in
amd64 | arm64) ;;
*) die "Unsupported target architecture: $ARCH (supported: amd64, arm64)" ;;
esac

# --- Layer 1: JSON Schema validation (mandatory, no bypass) ----------------

log "Validating lockfile against JSON Schema"
python3 - "$SCHEMA" "$LOCKFILE" <<'PYEOF' || die "Lockfile failed JSON Schema validation"
import json
import sys

try:
    import jsonschema
except ImportError:
    sys.stderr.write(
        "python3-jsonschema is required for lockfile validation\n"
    )
    sys.exit(1)

with open(sys.argv[1], encoding="utf-8") as handle:
    schema = json.load(handle)
with open(sys.argv[2], encoding="utf-8") as handle:
    lockfile = json.load(handle)

validator_cls = jsonschema.validators.validator_for(schema)
validator_cls.check_schema(schema)
errors = sorted(
    validator_cls(schema).iter_errors(lockfile),
    key=lambda err: list(err.absolute_path),
)
if errors:
    for err in errors:
        path = "/".join(str(part) for part in err.absolute_path) or "<root>"
        sys.stderr.write(f"schema violation at {path}: {err.message}\n")
    sys.exit(1)
PYEOF

# --- Layer 2: structural checks with jq (defence in depth) -----------------

log "Running structural lockfile checks"

jq -e '.schemaVersion == 1' "$LOCKFILE" >/dev/null ||
    die "Unsupported lockfile schemaVersion"

BAD_METHODS=$(jq -r '
    .tools[]
    | select(.install.method | IN("binary", "tarball-bin", "tarball-tree") | not)
    | .name' "$LOCKFILE")
[[ -z "$BAD_METHODS" ]] || die "Unknown installation method for: ${BAD_METHODS//$'\n'/, }"

BAD_DIGESTS=$(jq -r '
    .tools[] as $t
    | $t.artifacts
    | to_entries[]
    | select(.value.sha256 | test("^[a-f0-9]{64}$") | not)
    | "\($t.name)/\(.key)"' "$LOCKFILE")
[[ -z "$BAD_DIGESTS" ]] || die "Malformed SHA-256 digest for: ${BAD_DIGESTS//$'\n'/, }"

BAD_ARCHES=$(jq -r '
    .tools[] as $t
    | $t.artifacts
    | keys[]
    | select(IN("amd64", "arm64") | not)
    | "\($t.name)/\(.)"' "$LOCKFILE")
[[ -z "$BAD_ARCHES" ]] || die "Unsupported architecture entries: ${BAD_ARCHES//$'\n'/, }"

BAD_URLS=$(jq -r '
    .tools[] as $t
    | $t.artifacts
    | to_entries[]
    | select(.value.url | startswith("https://") | not)
    | "\($t.name)/\(.key)"' "$LOCKFILE")
[[ -z "$BAD_URLS" ]] || die "Non-HTTPS artifact URLs for: ${BAD_URLS//$'\n'/, }"

log "Lockfile validation passed"

if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
    log "Validate-only mode requested: not installing tools"
    exit 0
fi

# --- Download, verify and install ------------------------------------------

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

install -d "$PREFIX/bin" "$PREFIX/lib"

in_selection() {
    local name="$1"
    [[ -z "$ONLY" ]] && return 0
    local item
    IFS=',' read -ra items <<<"$ONLY"
    for item in "${items[@]}"; do
        [[ "$item" == "$name" ]] && return 0
    done
    return 1
}

if [[ -n "$ONLY" ]]; then
    IFS=',' read -ra requested <<<"$ONLY"
    for item in "${requested[@]}"; do
        jq -e --arg n "$item" '.tools[] | select(.name == $n)' \
            "$LOCKFILE" >/dev/null ||
            die "Requested tool not present in lockfile: $item"
    done
fi

TOOL_NAMES=$(jq -r '.tools[].name' "$LOCKFILE")
INSTALLED=()

for name in $TOOL_NAMES; do
    in_selection "$name" || continue

    tool=$(jq -c --arg n "$name" '.tools[] | select(.name == $n)' "$LOCKFILE")
    version=$(jq -r '.version' <<<"$tool")
    method=$(jq -r '.install.method' <<<"$tool")

    artifact=$(jq -c --arg a "$ARCH" '.artifacts[$a] // empty' <<<"$tool")
    [[ -n "$artifact" ]] ||
        die "$name $version has no artifact for architecture $ARCH"

    url=$(jq -r '.url' <<<"$artifact")
    filename=$(jq -r '.filename' <<<"$artifact")
    expected_sha=$(jq -r '.sha256' <<<"$artifact")

    log "Fetching $name $version ($ARCH)"
    download="$WORKDIR/$filename"
    curl --fail --silent --show-error --location \
        --proto '=https' --tlsv1.2 \
        --retry 3 --retry-delay 2 --max-time 600 \
        --output "$download" "$url" ||
        die "Download failed for $name: $url"

    actual_sha=$(sha256sum "$download" | awk '{print $1}')
    if [[ "$actual_sha" != "$expected_sha" ]]; then
        die "Digest mismatch for $name ($filename): expected $expected_sha, got $actual_sha"
    fi
    log "Digest verified for $name ($actual_sha)"

    case "$method" in
    binary)
        install -m 0755 "$download" "$PREFIX/bin/$name"
        ;;
    tarball-bin)
        bin_path=$(jq -r '.binPath // empty' <<<"$artifact")
        [[ -n "$bin_path" ]] || die "$name: tarball-bin requires binPath"
        extract_dir="$WORKDIR/extract-$name"
        mkdir -p "$extract_dir"
        tar -xzf "$download" -C "$extract_dir" "$bin_path" ||
            die "$name: failed to extract $bin_path"
        install -m 0755 "$extract_dir/$bin_path" "$PREFIX/bin/$name"
        ;;
    tarball-tree)
        tree_dir=$(jq -r '.install.treeDir // empty' <<<"$tool")
        strip=$(jq -r '.install.stripComponents // 0' <<<"$tool")
        [[ -n "$tree_dir" ]] || die "$name: tarball-tree requires treeDir"
        dest="$PREFIX/lib/$tree_dir"
        rm -rf "$dest"
        mkdir -p "$dest"
        tar -xf "$download" -C "$dest" --strip-components="$strip" ||
            die "$name: failed to extract tree"
        while IFS=$'\t' read -r link target; do
            [[ -n "$link" ]] || continue
            [[ -e "$PREFIX/$target" ]] ||
                die "$name: symlink target missing: $PREFIX/$target"
            mkdir -p "$(dirname "$PREFIX/$link")"
            rel_target=$(realpath --relative-to="$(dirname "$PREFIX/$link")" \
                "$PREFIX/$target")
            ln -sfn "$rel_target" "$PREFIX/$link"
        done < <(jq -r '.install.symlinks[] | [.link, .target] | @tsv' <<<"$tool")
        ;;
    *)
        die "Unknown installation method for $name: $method"
        ;;
    esac

    rm -f "$download"
    INSTALLED+=("$name")
done

# --- Installed version validation ------------------------------------------

log "Validating installed tool versions"
export PATH="$PREFIX/bin:$PATH"

for name in "${INSTALLED[@]}"; do
    tool=$(jq -c --arg n "$name" '.tools[] | select(.name == $n)' "$LOCKFILE")
    version_cmd=$(jq -r '.versionCommand' <<<"$tool")
    version_pattern=$(jq -r '.versionPattern' <<<"$tool")

    read -ra cmd_parts <<<"$version_cmd"
    cmd_bin="$PREFIX/bin/${cmd_parts[0]}"
    [[ -x "$cmd_bin" ]] || die "$name: installed binary missing: $cmd_bin"
    output=$("$cmd_bin" "${cmd_parts[@]:1}" 2>&1) ||
        die "$name: version command failed: $version_cmd"
    if ! grep -Eq "$version_pattern" <<<"$output"; then
        die "$name: version output did not match '$version_pattern': $output"
    fi
    log "$name version confirmed"
done

log "Installed ${#INSTALLED[@]} tool(s) into $PREFIX"
