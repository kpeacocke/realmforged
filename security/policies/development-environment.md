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

Extensions must be explicitly approved.
Build warnings must be resolved.

## Verification limitations

Container isolation does not guarantee protection
from compromised development processes.

SSH agent forwarding permits signing and
authentication requests from accessible processes.

VS Code may expose host credential integrations.
These require independent verification.

Cross-platform compatibility must be tested.
OS package locking, SBOM generation and image
signing remain outstanding implementation controls.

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
