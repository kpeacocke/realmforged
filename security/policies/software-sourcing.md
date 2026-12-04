# Software Sourcing Policy

## Principles

- Prefer official upstream distributions for actively
  evolving development tools, SDKs and security scanners.
- Use Debian's signed package repositories for operating
  system utilities, system libraries and mature
  foundational tools.
- Never compile from source unless required.
- Never use unverified curl-to-shell installation.
- Never use mutable `latest` references in committed
  build definitions.
- Never invent versions, URLs, checksums, keys or
  signatures: resolve them from official sources.

## Sourcing tiers

### Debian signed repositories

Bash, Git, OpenSSH client, CA certificates, curl, jq,
ripgrep, findutils, tar, gzip, unzip, xz-utils,
Python 3, Make, GCC, G++, pkg-config, OpenSSL, GnuPG,
ShellCheck and yamllint.

Trust: Debian archive signing keys verified by APT.
The base image is pinned by digest.

ShellCheck and yamllint are mature, slowly evolving
tools; the Debian packages are current and signed, so
they are deliberately sourced from Debian rather than
upstream binaries.

### Upstream release artifacts

GitHub CLI, Node.js 24 LTS, pnpm, Just, Gitleaks,
Zizmor, actionlint, OSV-Scanner, Trivy, Syft, Cosign
and Conftest.

Source of truth: `.devcontainer/toolchain.lock.json`,
validated against `.devcontainer/toolchain.schema.json`.

### Locked package manifests

Prettier and markdownlint-cli2 are installed through
`package.json` and `pnpm-lock.yaml` with
`--frozen-lockfile --ignore-scripts`.

## Verification requirements

For every upstream tool the lockfile records:

- Publisher and source repository.
- Exact approved version.
- AMD64 and ARM64 artifact URLs.
- Architecture-specific SHA-256 digests.
- The applicable licence.
- A version verification command and pattern.
- The strongest available publisher authentication.

Builds fail when any digest, architecture, method or
version check fails.

## Integrity versus publisher authentication

Checksum pinning proves the artifact is byte-identical
to the one reviewed when the lockfile was updated.
It does not prove who published it.

Publisher authentication is performed when the
lockfile is updated, using the strongest mechanism
each upstream provides:

| Mechanism | Tools |
| --- | --- |
| GPG-signed checksum manifest | Node.js |
| Sigstore bundle on checksums | Trivy, Syft, Cosign |
| SLSA provenance | OSV-Scanner |
| GitHub artifact attestation | GitHub CLI, pnpm, Zizmor, actionlint, Conftest |
| Checksum manifest only | Just, Gitleaks |

Where upstream publishes no checksum manifest
(pnpm, Zizmor), digests are computed from artifacts
fetched over TLS from the official origin and
cross-checked against GitHub artifact attestations.
These entries are marked `maintainer-recorded` and
require explicit re-verification at every update.

Newly discovered checksums are never trusted
automatically. See
[docs/toolchain-maintenance.md](../../docs/toolchain-maintenance.md).
