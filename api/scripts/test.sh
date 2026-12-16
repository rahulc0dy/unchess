#!/usr/bin/env bash
# Runs the API tests against a throwaway Postgres in Docker.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=uncastle-api-test
if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
	docker run --rm -d --name "$NAME" -p 127.0.0.1:55432:5432 -e POSTGRES_PASSWORD=test postgres:17-alpine >/dev/null
fi
for _ in $(seq 1 60); do
	if docker exec "$NAME" pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; then
		break
	fi
	sleep 1
done
docker exec "$NAME" pg_isready -U postgres -h 127.0.0.1 >/dev/null
export TEST_DATABASE_URL="postgres://postgres:test@127.0.0.1:55432/postgres?sslmode=disable"
go test -count=1 ./... "$@"
