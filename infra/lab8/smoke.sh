#!/usr/bin/env bash
set -euo pipefail

version="${1:-$(git rev-parse --short=12 HEAD)}"
image="${SMOKE_IMAGE:-timecapsule-ci:$version}"
name="timecapsule-ci-$$"
db="$name-db"
web="$name-web"

cleanup() {
    docker rm -f -v "$web" "$db" >/dev/null 2>&1 || true
    docker network rm "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [[ -n "${SMOKE_IMAGE:-}" ]]; then
    docker pull --platform linux/amd64 "$image"
else
    docker build --platform linux/amd64 --build-arg "APP_VERSION=$version" -t "$image" .
fi
docker run --rm --entrypoint sh "$image" -ec '
    find bin src public views -name "*.php" -print0 | xargs -0 -n 1 php -l
    test ! -e .env
    test ! -d storage/uploads || test -z "$(ls -A storage/uploads)"
'
docker network create "$name" >/dev/null
docker run -d --name "$db" --network "$name" \
    -e POSTGRES_DB=timecapsule -e POSTGRES_USER=smoke \
    -e POSTGRES_PASSWORD=local-smoke-only postgres:16-alpine >/dev/null
for attempt in {1..60}; do
    if docker exec "$db" pg_isready -h 127.0.0.1 -U smoke -d timecapsule >/dev/null 2>&1; then
        break
    fi
    sleep 2
done

docker run -d --name "$web" --network "$name" -p 127.0.0.1::80 \
    -e DB_HOST="$db" -e DB_NAME=timecapsule -e DB_USER=smoke -e DB_PASSWORD=local-smoke-only \
    -e DB_INIT_ON_START=true -e AUTH_ENABLED=false "$image" >/dev/null
address=$(docker port "$web" 80/tcp)
body=
for attempt in {1..30}; do
    if body=$(curl -fsS --max-time 3 "http://$address/health" 2>/dev/null); then
        break
    fi
    sleep 2
done
if [[ "$body" != *'"db":"ok"'* ]]; then
    docker logs "$web" >&2
    exit 1
fi
page=$(curl -fsS --max-time 5 "http://$address/")
[[ "$page" == *"Served by"* && "$page" == *"Version <code>$version</code>"* ]]
printf 'PostgreSQL and HTTP health check passed. Footer version: %s\n' "$version"
