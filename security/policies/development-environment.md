# Development Environment Security Policy

## Supported platforms

- macOS ARM64 with Docker Desktop.
- Windows AMD64 with Docker Desktop and WSL2.
- Linux ARM64 and AMD64 with Docker Engine.

Project development tools are provided through the
repository-managed Dev Container.

## Container security

- Run as a non-root user.
- Drop unnecessary Linux capabilities.
- Prevent privilege escalation.
- Maintain seccomp filtering.
- Never use privileged containers.
- Never mount the Docker engine socket.
- Never mount private SSH keys.
- Never mount the entire host home directory.
- Never expose production credentials.

## Developer identity

SSH agent forwarding is permitted for authentication
and commit signing.

Private keys remain on their originating workstation.

Each workstation uses independently registered keys.

Forwarded agents are privileged resources.
Their availability must be limited where practical.

GitHub CLI credentials must be repository-scoped.
Administrative credentials remain outside the container.

## AI-assisted development

Copilot and other agents are untrusted developers.

Global tool auto-approval is prohibited.
Terminal sandboxing must be used where supported.

Agents must not independently sign commits, push
changes, merge pull requests or administer GitHub.

Human approval is required for privileged operations.

## Software supply chain

Base images must be pinned by digest.
Additional tools must be version-pinned and verified.

Independently downloaded tools are governed by the
toolchain lockfile and the
[software sourcing policy](software-sourcing.md).

Extensions must be explicitly approved.
Build warnings must be resolved.

## Container architecture

The image is built in stages: tools are downloaded
and verified against
`.devcontainer/toolchain.lock.json` in an acquisition
stage; only verified binaries reach the final image.
Download archives and acquisition state never do.

On Linux hosts, workspace file ownership is handled
by the Dev Containers `updateRemoteUserUID` mechanism
at container creation. Privileged containers are
never used for compatibility fixes.

## Verification limitations

Container isolation does not guarantee protection
from compromised development processes.

SSH agent forwarding permits signing and
authentication requests from accessible processes,
including unsandboxed agents running in the
container. This is a documented residual risk;
human approval remains required for signing,
pushing, merging and repository administration.

VS Code may expose host credential integrations.
These require independent verification.

Cross-platform compatibility must be tested.

SBOM generation and vulnerability scanning for the
development image run in CI. Image signing and
provenance attestation are defined in the
[CI security architecture](ci-security.md) and
activate with the publishing milestone. Debian
packages are installed from the signed stable
repository at build time and are not individually
version-locked; the pinned base digest and rebuild
cadence bound this exposure.

## Credential management

- Avoid additional personal access tokens.
- Use host SSH agent forwarding for Git authentication
  and cryptographic commit signing.
- Keep private keys on their originating workstation.
- Use the existing browser session for GitHub management.
- Keep privileged GitHub CLI authentication on the host.
- Use short-lived workload credentials in CI.
- Never expose production credentials to development.
- Treat forwarded SSH agents as privileged resources.
- Require human approval for signing and publishing.
