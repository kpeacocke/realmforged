# CI Security Architecture

## Runners

GitHub-hosted standard runners only:

- `ubuntu-24.04` (AMD64).
- `ubuntu-24.04-arm` (ARM64).

Both are free for public repositories. Self-hosted
runners and privileged job containers are prohibited
and rejected by policy.

## Trust boundaries

Untrusted zone: pull request validation.

- Triggered by `pull_request` only.
- `pull_request_target` is prohibited by Conftest
  policy and zizmor.
- Top-level `permissions: {}`; jobs receive at most
  `contents: read`.
- `persist-credentials: false` on every checkout.
- No repository secrets are available to validation.

Trusted zone: publishing (not yet enabled).

- Publication of images to GHCR is deferred until the
  verification workflows have passed consistently and
  a maintainer explicitly approves enabling it.

## Workflow integrity

- Every external action is pinned to a full immutable
  commit SHA, with the reviewed tag in a comment.
- Mandatory jobs feed the aggregate `CI result` check;
  it fails when any dependency fails, is cancelled, or
  is skipped unexpectedly, so a skipped job can never
  appear as successful validation.
- Concurrency groups cancel superseded pull request
  runs; every job declares `timeout-minutes`.
- Security tools run from the digest-verified
  toolchain lockfile rather than third-party actions,
  minimising the action supply chain surface.

## Checks

| Check | Purpose |
| --- | --- |
| ShellCheck | Shell script linting |
| actionlint and zizmor | Workflow linting and audit |
| YAML, Markdown and formatting | Configuration hygiene |
| Policy validation | Conftest/Rego security policies |
| Toolchain integrity (amd64, arm64) | Lockfile schema, digest and version verification |
| Dev Container build (amd64, arm64) | Image build, in-container verification, Trivy scan, SBOM |
| Gitleaks secret scan | Full-history secret detection |
| OSV dependency scan | Known-vulnerability detection |
| Dependency review | Pull request dependency vetting |
| CI result | Aggregate mandatory gate |

`CI result` is the stable name intended for use as a
required status check on protected branches
(maintainer-controlled repository setting).

## Artifact integrity and signing architecture

Implemented now:

- SPDX SBOMs are generated with Syft for both image
  architectures on every build and retained as
  workflow artifacts.
- Images are vulnerability-scanned with Trivy before
  any future publication step.

Defined for the publishing milestone (not enabled):

- A separate trusted workflow, isolated from pull
  request validation, builds and pushes images to
  GHCR using the ephemeral `GITHUB_TOKEN` workload
  identity with `packages: write` scoped to that
  workflow only.
- Images are signed keylessly with Cosign through
  Sigstore using GitHub OIDC workload identity, and
  build provenance is recorded with GitHub artifact
  attestations (`actions/attest-build-provenance`).
- SBOMs are attached as registry referrers.
- No long-lived registry or signing credentials are
  created at any point.

Enabling publication requires explicit maintainer
approval and a reviewed pull request.
