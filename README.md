# Realmforged

Open-source narrative tabletop campaign companion.

An independent, unofficial Age of Sigmar Path to Glory
campaign companion. Not affiliated with or endorsed by
Games Workshop. Licensed under AGPL-3.0.

## Status

Milestone M00: secure development foundation.
The application is not yet implemented.

## Development

Development happens inside the repository-managed
Dev Container (VS Code Insiders + Dev Containers).

- [Onboarding guide](docs/onboarding.md)
- [Toolchain maintenance](docs/toolchain-maintenance.md)
- [Development environment policy](security/policies/development-environment.md)
- [Software sourcing policy](security/policies/software-sourcing.md)
- [CI security architecture](security/policies/ci-security.md)
- [Threat model](security/threat-model.md)
- [Security policy](SECURITY.md)

Common tasks:

```sh
just doctor     # verify the environment baseline
just validate   # run all local validation
```
