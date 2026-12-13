#!/usr/bin/env bash
# Pull the requirement images published by publish-req-images.yml and give them
# the local tags the measure scripts use by default.
# Usage: pull-requirement-images.sh
# Env: REQ_IMAGES      registry path prefix (default ghcr.io/<owner>/amcheck-req,
#                      owner from GITHUB_REPOSITORY_OWNER, lowercased)
#      REQ_IMAGES_TAG  tag to pull (default latest)
# The four images are base, xvfb, gl and evidence; each becomes
# amcheck-req-<name>:local.
set -euo pipefail

owner=${GITHUB_REPOSITORY_OWNER:?the repository owner is not set (GITHUB_REPOSITORY_OWNER)}
prefix=${REQ_IMAGES:-ghcr.io/$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')/amcheck-req}
tag=${REQ_IMAGES_TAG:-latest}

for img in base xvfb gl evidence; do
  docker pull -q "$prefix-$img:$tag"
  docker tag "$prefix-$img:$tag" "amcheck-req-$img:local"
done
