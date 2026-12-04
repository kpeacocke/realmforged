# Toolchain Maintenance

## Source of truth

`.devcontainer/toolchain.lock.json` pins every
independently downloaded tool: version, source,
per-architecture URL and SHA-256 digest, licence,
verification metadata and a version check command.

`.devcontainer/toolchain.schema.json` defines its
structure. The installer validates the lockfile
against the schema and rejects unsupported
architectures, malformed digests, non-HTTPS URLs and
unknown installation methods before anything is
downloaded.

## Update workflow

1. Run the proposal script on a trusted workstation:

   ```sh
   just toolchain-update-proposal
   ```

   It resolves current upstream versions, downloads
   candidate artifacts, cross-checks upstream checksum
   manifests, verifies publisher authentication where
   available (GPG for Node.js, GitHub attestations,
   Sigstore bundles) and writes
   `toolchain.lock.proposed.json` plus a report.
   It never modifies the lockfile.

2. Review the report. Complete every item marked
   `MANUAL VERIFICATION REQUIRED`, including Sigstore
   bundle verification with Cosign and upstream
   release note review.

3. Review the diff between the proposal and the
   lockfile. Never accept a checksum change without
   understanding the corresponding release.

4. Replace `toolchain.lock.json` with the reviewed
   proposal in a focused pull request. CI re-verifies
   every digest and version on both architectures and
   rebuilds the development image.

5. Rebuild the Dev Container and run `just validate`.

Newly discovered checksums are never trusted
automatically. Dependabot maintains the base image
digest, GitHub Actions pins and npm dev dependencies
through pull requests with the same review bar;
automatic merging is disabled.

## Developer tasks

| Task | Purpose | Failure behaviour |
| --- | --- | --- |
| `just doctor` | Environment security baseline and pinned version verification | Non-zero on any failed check |
| `just versions` | Print exact tool versions | Non-zero if a tool is missing |
| `just lint` | Shell, workflow, YAML, Markdown, formatting | Non-zero on any finding |
| `just policy` | Conftest security policies | Non-zero on any violation |
| `just security` | Gitleaks, OSV-Scanner, Trivy | Non-zero on findings |
| `just test` | Script test suites | Non-zero on test failure |
| `just validate` | All of the above plus lockfile validation | Non-zero on first failing group |
| `just toolchain-validate` | Lockfile schema and structure only | Non-zero on invalid lockfile |
| `just toolchain-update-proposal` | Propose lockfile updates for review | Non-zero on resolution or verification failure |

No task reports success without performing its checks.
The same entry points run in CI.

The local filesystem scan and CI image scan use the
repository's `trivy.yaml`: the vulnerability database
comes from GHCR first, with public ECR as an alternative,
and acquisition has a 15-minute timeout. Trivy falls
back for supported transient errors, such as HTTP 429
or 5xx, but not every connection failure. Trivy updates
the database normally and fails the scan if it cannot
acquire a usable database. Both scans fail on HIGH or
CRITICAL findings, including unfixed vulnerabilities.
Anonymous Trivy telemetry is disabled.

Local workflow linting (`just lint-workflows`) and CI
also verify that `trivy.yaml` exists both in the working
tree and as a file in the current Git commit (`HEAD`).
An untracked or merely staged configuration does not
satisfy this check.

## Building the image

Docker is intentionally unavailable inside the
development container. Build and test from a trusted
host at the repository root:

```sh
docker build --pull \
  --tag realmforged-dev:local \
  --file .devcontainer/Dockerfile \
  .devcontainer

docker run --rm \
  --cap-drop=ALL \
  --security-opt no-new-privileges:true \
  --pids-limit 512 \
  --volume "$PWD/.devcontainer/scripts:/opt/ci-scripts:ro" \
  realmforged-dev:local \
  bash /opt/ci-scripts/verify-environment.sh
```

Or simply rebuild the Dev Container in VS Code
("Dev Containers: Rebuild Container"), which runs the
verification script on attach.
