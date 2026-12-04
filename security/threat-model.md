# Initial Threat Model

Scope: milestone M00, the secure development
foundation. The application itself does not yet exist.

Status classification used below:

- **Implemented**: control exists in this repository.
- **Tested**: control has automated or recorded
  verification evidence.
- **Future**: required but not yet implemented.

## Assets

- Repository source and configuration integrity.
- Developer workstation credentials (SSH agent,
  GitHub CLI session, browser session).
- CI workload identity and repository permissions.
- Development container images and their consumers.
- Future player campaign data (none exists yet).

## Threats and controls

### Compromised upstream dependencies

Threat: a tool release or package is malicious or
tampered with in transit.

- Digest-pinned base image. Implemented, tested
  (CI base image consistency check).
- SHA-256 pinning of every upstream artifact via the
  toolchain lockfile. Implemented, tested
  (install and CI verification on both architectures).
- Publisher authentication at lockfile update time.
  Implemented (update script); evidence recorded per
  update. GPG, Sigstore and attestation verification
  in CI on every build: future.
- Locked npm manifests with scripts disabled.
  Implemented, tested (frozen lockfile in CI).
- OSV and Trivy scanning. Implemented, tested in CI.
- Compromise of an upstream project's own release
  signing: residual risk, mitigated by version pinning
  and maintainer review of updates.

### Malicious GitHub Actions

Threat: a third-party action exfiltrates credentials
or tampers with builds.

- All actions pinned to full commit SHAs. Implemented,
  tested (Conftest policy, zizmor, Dependabot review).
- Minimal workflow permissions, no write defaults.
  Implemented, tested (Conftest policy).
- Credential persistence disabled at checkout.
  Implemented, tested (Conftest policy).
- Third-party action count minimised by installing
  pinned tools from the lockfile instead. Implemented.

### Malicious pull requests

Threat: untrusted contributions execute code in a
privileged context or smuggle malicious changes.

- Untrusted contributions validated with
  `pull_request`; `pull_request_target` prohibited.
  Implemented, tested (Conftest policy).
- No repository secrets exposed to validation jobs.
  Implemented.
- Aggregate `ci-result` check fails on skipped,
  failed or cancelled mandatory jobs. Implemented.
- Mandatory status checks and human review on
  protected branches: maintainer-controlled repository
  setting. Future (verify configuration).
- Dependency review on pull requests. Implemented.

### Agent credential misuse

Threat: an AI agent or compromised development process
uses forwarded credentials to sign, push or administer.

- Private keys never enter the container; agent
  forwarding only. Implemented, tested
  (verification script detects key material).
- Forwarded SSH agents are reachable by any process
  in the container, including agents: documented
  residual risk requiring human approval for signing
  and pushing. Implemented (policy), not technically
  enforced inside the container.
- No personal access tokens created or stored;
  environment token detection. Implemented, tested.
- Agent instructions are not security boundaries;
  technical controls (no Docker socket, dropped
  capabilities, no-new-privileges) limit blast
  radius. Implemented, tested.

### Container escape

Threat: code inside the development container
compromises the host.

- Non-root user, all capabilities dropped,
  no-new-privileges, seccomp filtering, PID limits.
  Implemented, tested (verification script and CI).
- No Docker socket, no privileged mode. Implemented,
  tested.
- Kernel vulnerabilities in Docker Desktop or WSL2:
  residual risk, mitigated by host updates
  (maintainer responsibility).

### Workspace tampering

Threat: malicious modification of workspace files to
subvert builds or reviews.

- The workspace bind mount is writable by design;
  tampering protection relies on Git history review,
  secret scanning of full history, signed commits
  (host-side) and mandatory CI validation.
  Implemented in part; commit signature enforcement
  on protected branches: future.
- Toolchain updates proposed only by a reviewed
  script with a human-reviewed diff. Implemented.

## Out of scope for M00

- Application-level threats (no application exists).
- Production deployment and hosting.
- Player data protection (no data is collected).

These will be modelled before the relevant milestones.
