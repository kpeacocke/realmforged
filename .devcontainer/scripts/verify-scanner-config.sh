#!/usr/bin/env bash

set -euo pipefail

if [[ ! -f trivy.yaml ]]; then
    echo "ERROR: Trivy configuration trivy.yaml is missing from the working tree." >&2
    exit 1
fi

if ! git cat-file blob HEAD:trivy.yaml >/dev/null; then
    echo "ERROR: Trivy configuration trivy.yaml must exist in the committed repository (HEAD)." >&2
    exit 1
fi

echo "Trivy configuration exists in the working tree and committed repository."
