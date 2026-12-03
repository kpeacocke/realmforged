# Developer Onboarding

## Supported platforms

| Platform | Requirements |
| --- | --- |
| macOS ARM64 | Docker Desktop |
| Windows AMD64 | Docker Desktop with the WSL2 backend |
| Linux AMD64/ARM64 | Docker Engine |

All platforms use VS Code Insiders with the
Dev Containers extension. Development tools live in
the container, not on the host.

## First-time setup

1. Install Docker and VS Code Insiders with the
   Dev Containers extension.
2. Register a per-workstation SSH key with GitHub for
   authentication and commit signing. Private keys
   never leave the workstation.
3. Enable SSH agent forwarding for the Dev Container
   (the Dev Containers extension forwards the host
   agent automatically when `SSH_AUTH_SOCK` is set).
4. Clone the repository and open it in VS Code
   Insiders. Choose "Reopen in Container".
5. The container builds from the digest-pinned
   Dockerfile, verifying every tool against
   `.devcontainer/toolchain.lock.json`.
6. On attach, `verify-environment.sh` runs
   automatically and must pass.

## Linux file ownership

The container runs as the non-root `developer` user
(UID/GID 1000). On Linux hosts with a different UID,
the Dev Containers `updateRemoteUserUID` setting
rewrites the container user's UID/GID at creation so
workspace files keep correct ownership without a
privileged container. No action is required.

## Windows notes

Clone the repository inside the WSL2 filesystem for
performance and correct file permissions. Run your
SSH agent inside WSL2 so the Dev Container can use it.

## Daily verification

```sh
just doctor      # environment security baseline
just validate    # full local validation
```

## Credential rules

- Never copy private keys or tokens into the
  container or repository.
- GitHub CLI authentication, when needed, uses
  explicitly authorised interactive OAuth initiated
  by you; prefer repository-scoped access.
- The forwarded SSH agent can sign and authenticate
  on your behalf: treat prompts seriously and approve
  signing, pushing and merging manually.
- Keep administrative GitHub access in your browser
  on the host, not in the container.

See
[security/policies/development-environment.md](../security/policies/development-environment.md)
for the complete policy.
