ARG BASE_IMAGE=docker.io/library/debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

FROM ${BASE_IMAGE}

ARG USERNAME=developer
ARG USER_UID=1000
ARG USER_GID=1000

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        git \
        gh \
        jq \
        openssh-client \
        shellcheck \
        procps \
        findutils \
        ripgrep \
        tar \
        gzip \
        unzip \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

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
