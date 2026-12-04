# Realmforged hardened development container.
#
# Multi-stage build:
#   1. toolchain  - downloads and verifies independently sourced tools
#                   against .devcontainer/toolchain.lock.json.
#   2. devcontainer - final development environment. No download
#                   archives or acquisition tooling state is carried
#                   into this stage; only verified binaries are copied.
#
# The base image digest below is the single authoritative reference and
# must match baseImage.digest in toolchain.lock.json (enforced in CI).

ARG BASE_IMAGE=docker.io/library/debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

# ---------------------------------------------------------------------------
# Stage 1: tool acquisition and verification
# ---------------------------------------------------------------------------
FROM ${BASE_IMAGE} AS toolchain

ARG TARGETARCH

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        jq \
        python3 \
        python3-jsonschema \
        tar \
        gzip \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

COPY toolchain.lock.json toolchain.schema.json /toolchain/
COPY scripts/install-toolchain.sh /toolchain/scripts/install-toolchain.sh

RUN bash /toolchain/scripts/install-toolchain.sh \
        --arch "${TARGETARCH}" \
        --prefix /staging/usr/local \
        --lockfile /toolchain/toolchain.lock.json \
        --schema /toolchain/toolchain.schema.json

# ---------------------------------------------------------------------------
# Stage 2: final development environment
# ---------------------------------------------------------------------------
FROM ${BASE_IMAGE} AS devcontainer

ARG USERNAME=developer
ARG USER_UID=1000
ARG USER_GID=1000

LABEL org.opencontainers.image.title="Realmforged development container" \
      org.opencontainers.image.source="https://github.com/kpeacocke/realmforged" \
      org.opencontainers.image.licenses="AGPL-3.0-only" \
      org.opencontainers.image.description="Hardened, reproducible development environment for Realmforged"

# Operating system utilities and mature foundational tools come from
# Debian's signed package repositories (see
# security/policies/software-sourcing.md).
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        findutils \
        g++ \
        gcc \
        git \
        gnupg \
        gzip \
        jq \
        make \
        openssh-client \
        openssl \
        pkg-config \
        procps \
        python3 \
        python3-jsonschema \
        ripgrep \
        shellcheck \
        tar \
        unzip \
        xz-utils \
        yamllint \
    && rm -rf /var/lib/apt/lists/*

# Verified, digest-pinned upstream tools from the acquisition stage.
COPY --from=toolchain /staging/usr/local/ /usr/local/

# Lockfile, schema and scripts kept in-image so the environment can
# re-verify itself (just doctor / just validate).
COPY toolchain.lock.json toolchain.schema.json /opt/realmforged/toolchain/
COPY scripts/install-toolchain.sh /opt/realmforged/toolchain/scripts/install-toolchain.sh

RUN groupadd --gid "${USER_GID}" "${USERNAME}" \
    && useradd \
        --uid "${USER_UID}" \
        --gid "${USER_GID}" \
        --create-home \
        --shell /bin/bash \
        "${USERNAME}" \
    && install -d \
        -o "${USERNAME}" \
        -g "${USERNAME}" \
        /workspaces

ENV HOME=/home/developer

WORKDIR /workspaces

USER developer

CMD ["sleep", "infinity"]
