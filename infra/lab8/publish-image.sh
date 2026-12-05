#!/usr/bin/env bash
set -euo pipefail

: "${AWS_REGION:=eu-central-1}"
: "${ECR_REPOSITORY:=timecapsule-dev}"
tag="$(git rev-parse --short=12 HEAD)"
registry="$(aws sts get-caller-identity --query Account --output text).dkr.ecr.$AWS_REGION.amazonaws.com"
image="$registry/$ECR_REPOSITORY:$tag"

digest=$(aws ecr batch-get-image --repository-name "$ECR_REPOSITORY" --image-ids "imageTag=$tag" \
    --query 'images[0].imageId.imageDigest' --output text)
if [[ "$digest" == None || -z "$digest" ]]; then
    aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
    docker build --platform linux/amd64 --build-arg "APP_VERSION=$tag" -t "$image" .
    docker push "$image"
    digest=$(aws ecr batch-get-image --repository-name "$ECR_REPOSITORY" --image-ids "imageTag=$tag" \
        --query 'images[0].imageId.imageDigest' --output text)
fi
[[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]]
printf 'ECR image tag: %s\n' "$tag" >&2
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf 'image=%s/%s@%s\n' "$registry" "$ECR_REPOSITORY" "$digest" >> "$GITHUB_OUTPUT"
else
    printf '%s/%s@%s\n' "$registry" "$ECR_REPOSITORY" "$digest"
fi
