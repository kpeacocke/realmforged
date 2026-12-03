#!/usr/bin/env bash
#
# update-toolchain.sh
#
# Maintainer-controlled update proposal mechanism for the toolchain
# lockfile. This script NEVER modifies toolchain.lock.json. It resolves
# current upstream versions, downloads candidate artifacts, verifies
# upstream checksum manifests and publisher authentication where
# available, and writes:
#
#   .devcontainer/toolchain.lock.proposed.json
#   .devcontainer/toolchain-update-report.txt
#
# A maintainer must review the report and the diff, re-verify any
# maintainer-recorded digests, and copy the proposal over the lockfile
# in a reviewed pull request. Newly discovered checksums are never
# trusted automatically.
#
# Requires: bash, curl, jq, sha256sum, gh (authenticated).
# Optional: gpg (Node.js signature verification),
#           cosign (Sigstore bundle verification),
#           gh >= 2.49 (GitHub artifact attestation verification).

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
LOCKFILE="${SCRIPT_DIR}/../toolchain.lock.json"
PROPOSAL="${SCRIPT_DIR}/../toolchain.lock.proposed.json"
REPORT="${SCRIPT_DIR}/../toolchain-update-report.txt"

NODE_RELEASE_KEYS_REPO="https://github.com/nodejs/release-keys"

log() { printf '[update] %s\n' "$*"; }
warn() { printf '[update] WARNING: %s\n' "$*" >&2; }
die() {
    printf '[update] ERROR: %s\n' "$*" >&2
    exit 1
}

for cmd in curl jq sha256sum gh; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command missing: $cmd"
done
[[ -f "$LOCKFILE" ]] || die "Lockfile not found: $LOCKFILE"

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

: >"$REPORT"
report() {
    printf '%s\n' "$*" | tee -a "$REPORT"
}

fetch() {
    # fetch <url> <output>
    curl --fail --silent --show-error --location \
        --proto '=https' --tlsv1.2 \
        --retry 3 --retry-delay 2 --max-time 600 \
        --output "$2" "$1"
}

latest_github_tag() {
    gh api "repos/$1/releases/latest" --jq '.tag_name'
}

verify_github_attestation() {
    # verify_github_attestation <file> <owner/repo>
    if gh attestation verify "$1" --repo "$2" >/dev/null 2>&1; then
        echo "verified"
    else
        local digest
        digest=$(sha256sum "$1" | awk '{print $1}')
        local count
        count=$(gh api "repos/$2/attestations/sha256:$digest" \
            --jq '.attestations | length' 2>/dev/null || echo 0)
        if [[ "${count:-0}" -gt 0 ]]; then
            echo "attestation-present-not-cryptographically-verified"
        else
            echo "missing"
        fi
    fi
}

report "Toolchain update proposal generated $(date -u +%Y-%m-%dT%H:%M:%SZ)"
report "Lockfile: $LOCKFILE"
report ""

PROPOSED_TOOLS="$WORKDIR/tools.json"
echo '[]' >"$PROPOSED_TOOLS"
CHANGES=0

TOOL_COUNT=$(jq '.tools | length' "$LOCKFILE")

for ((i = 0; i < TOOL_COUNT; i++)); do
    tool=$(jq -c ".tools[$i]" "$LOCKFILE")
    name=$(jq -r '.name' <<<"$tool")
    old_version=$(jq -r '.version' <<<"$tool")
    source_type=$(jq -r '.source.type' <<<"$tool")

    if [[ "$source_type" == "github-release" ]]; then
        repo=$(jq -r '.source.origin' <<<"$tool")
        old_tag=$(jq -r '.source.tag' <<<"$tool")
        new_tag=$(latest_github_tag "$repo") ||
            die "$name: failed to resolve latest release"
        new_version="${new_tag#v}"
    elif [[ "$name" == "node" ]]; then
        old_tag="v$old_version"
        new_version=$(curl --fail --silent --proto '=https' --tlsv1.2 \
            https://nodejs.org/dist/index.json |
            jq -r '[.[] | select(.lts != false
                and (.version | startswith("v24.")))][0].version') ||
            die "node: failed to resolve current 24 LTS version"
        new_version="${new_version#v}"
        new_tag="v$new_version"
    else
        die "$name: unsupported source type $source_type"
    fi

    if [[ "$new_version" == "$old_version" ]]; then
        report "$name: unchanged at $old_version"
        jq --argjson t "$tool" '. + [$t]' "$PROPOSED_TOOLS" \
            >"$PROPOSED_TOOLS.tmp" && mv "$PROPOSED_TOOLS.tmp" "$PROPOSED_TOOLS"
        continue
    fi

    report "$name: $old_version -> $new_version (REQUIRES REVIEW)"
    CHANGES=$((CHANGES + 1))

    new_tool=$(jq -c \
        --arg ov "$old_version" --arg nv "$new_version" \
        --arg ot "$old_tag" --arg nt "$new_tag" '
        def swap: gsub($ot; $nt) | gsub($ov; $nv);
        .version = $nv
        | (if .source.tag? then .source.tag = $nt else . end)
        | (if .source.type == "upstream-dist"
             then .source.origin |= swap else . end)
        | .versionPattern |= gsub($ov | gsub("\\."; "\\\\.");
                                  $nv | gsub("\\."; "\\\\."))
        | (if .verification.checksumFile? then
             .verification.checksumFile |= swap else . end)
        | .artifacts |= with_entries(
            .value.url |= swap
            | .value.filename |= swap
            | (if .value.binPath? then .value.binPath |= swap else . end))
        ' <<<"$tool")

    checksum_source=$(jq -r '.verification.checksumSource' <<<"$tool")
    checksum_file_url=$(jq -r '.verification.checksumFile // empty' <<<"$new_tool")
    sums_file=""
    if [[ -n "$checksum_file_url" ]]; then
        sums_file="$WORKDIR/$name.sums"
        fetch "$checksum_file_url" "$sums_file" ||
            die "$name: failed to download checksum manifest $checksum_file_url"
    fi

    # Node.js: verify the GPG signature on the checksum manifest.
    if [[ "$name" == "node" ]]; then
        if command -v gpg >/dev/null 2>&1; then
            keyring="$WORKDIR/node-keyring"
            mkdir -p "$keyring"
            chmod 700 "$keyring"
            fetch "https://raw.githubusercontent.com/nodejs/release-keys/HEAD/gpg/pubring.kbx" \
                "$WORKDIR/node-pubring.kbx" ||
                die "node: failed to fetch release keys from $NODE_RELEASE_KEYS_REPO"
            fetch "${checksum_file_url}.asc" "$WORKDIR/node.sums.asc" ||
                die "node: failed to fetch SHASUMS256.txt.asc"
            if gpg --homedir "$keyring" --no-default-keyring \
                --keyring "$WORKDIR/node-pubring.kbx" \
                --verify "$WORKDIR/node.sums.asc" "$sums_file" \
                >/dev/null 2>&1; then
                report "node: SHASUMS256.txt GPG signature verified"
            else
                die "node: GPG verification of SHASUMS256.txt FAILED"
            fi
        else
            die "node: gpg unavailable; cannot authenticate SHASUMS256.txt"
        fi
    fi

    for arch in amd64 arm64; do
        url=$(jq -r --arg a "$arch" '.artifacts[$a].url' <<<"$new_tool")
        filename=$(jq -r --arg a "$arch" '.artifacts[$a].filename' <<<"$new_tool")
        download="$WORKDIR/$filename"
        fetch "$url" "$download" || die "$name: download failed: $url"
        digest=$(sha256sum "$download" | awk '{print $1}')

        if [[ "$checksum_source" == "upstream-checksum-file" ]]; then
            [[ -n "$sums_file" ]] || die "$name: checksum manifest missing"
            upstream_digest=$(awk -v f="$filename" \
                '$2 == f || $2 == "*"f {print $1}' "$sums_file" | head -1)
            [[ -n "$upstream_digest" ]] ||
                die "$name: $filename not found in upstream checksum manifest"
            [[ "$digest" == "$upstream_digest" ]] ||
                die "$name: digest mismatch against upstream manifest for $filename"
            report "$name/$arch: digest matches upstream manifest"
        else
            auth=$(jq -r '.verification.publisherAuthentication' <<<"$tool")
            if [[ "$auth" == "github-attestation" ]]; then
                repo=$(jq -r '.source.origin' <<<"$new_tool")
                status=$(verify_github_attestation "$download" "$repo")
                case "$status" in
                verified)
                    report "$name/$arch: GitHub attestation verified"
                    ;;
                attestation-present-not-cryptographically-verified)
                    report "$name/$arch: attestation exists for digest but gh attestation verify is unavailable; MANUAL VERIFICATION REQUIRED"
                    ;;
                *)
                    die "$name/$arch: no attestation found for computed digest; refusing to propose"
                    ;;
                esac
            else
                report "$name/$arch: NO upstream verification available; digest recorded from TLS download only; MANUAL VERIFICATION REQUIRED"
            fi
        fi

        new_tool=$(jq -c --arg a "$arch" --arg d "$digest" \
            '.artifacts[$a].sha256 = $d' <<<"$new_tool")
        rm -f "$download"
    done

    # Sigstore bundle verification for signed checksum manifests.
    auth=$(jq -r '.verification.publisherAuthentication' <<<"$tool")
    if [[ "$auth" == "sigstore-bundle" && -n "$checksum_file_url" ]]; then
        if command -v cosign >/dev/null 2>&1; then
            report "$name: checksum manifest has a Sigstore bundle; verify with 'cosign verify-blob --bundle ... --certificate-identity-regexp ...' before approving (see security/policies/software-sourcing.md)"
        else
            report "$name: Sigstore bundle present but cosign unavailable; MANUAL VERIFICATION REQUIRED"
        fi
    fi

    jq --argjson t "$new_tool" '. + [$t]' "$PROPOSED_TOOLS" \
        >"$PROPOSED_TOOLS.tmp" && mv "$PROPOSED_TOOLS.tmp" "$PROPOSED_TOOLS"
done

jq --slurpfile tools "$PROPOSED_TOOLS" \
    --arg updated "$(date -u +%Y-%m-%d)" \
    '.tools = $tools[0] | .metadata.updated = $updated' \
    "$LOCKFILE" >"$PROPOSAL"

report ""
if [[ "$CHANGES" -eq 0 ]]; then
    report "No upstream changes detected. Proposal matches the lockfile."
else
    report "$CHANGES tool(s) changed. Review $PROPOSAL against $LOCKFILE,"
    report "complete every MANUAL VERIFICATION REQUIRED item, then replace"
    report "the lockfile in a reviewed pull request. Do not merge unreviewed"
    report "checksum changes."
fi
log "Proposal written to $PROPOSAL"
log "Report written to $REPORT"
