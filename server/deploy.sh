#!/bin/bash
# Copy the server to a machine over SSH, build it, run the tests inside the new image against a
# throwaway database, back up the real one, then restart. Nothing restarts if a test fails.
# The machine keeps its own .env. Usage: server/deploy.sh [ssh-host]   (default: $PAPERLOFT_HOST or "my-server")
set -euo pipefail
cd "$(dirname "$0")"
HOST="${1:-${PAPERLOFT_HOST:-my-server}}"
DIR="${PAPERLOFT_DIR:-Desktop/notessync-ai/server}"
ssh "$HOST" "test -f '$DIR/.env'" || { echo "No $DIR/.env on $HOST: set the server up first (see README.md)."; exit 1; }
rsync -az --delete --exclude .env --exclude __pycache__ --exclude .pytest_cache --exclude .venv --exclude '*.egg-info' ./ "$HOST:$DIR/"
ssh "$HOST" bash -s -- "$DIR" <<'REMOTE'
set -euo pipefail
cd ~/"$1"
PORT=$(sed -n 's/^PORT=//p' .env); PORT="${PORT:-8800}"
STAMP=$(date +%Y-%m-%d-%H%M)
LOG=/tmp/paperloft-tests.log
docker image inspect notessync-api >/dev/null 2>&1 && docker tag notessync-api:latest "notessync-api:before-$STAMP"
docker compose build -q api

docker rm -f paperloft-test-db >/dev/null 2>&1 || true
trap 'docker rm -f paperloft-test-db >/dev/null 2>&1 || true' EXIT
docker run -d --rm --name paperloft-test-db --tmpfs /var/lib/postgresql/data -e POSTGRES_USER=t -e POSTGRES_PASSWORD=t -e POSTGRES_DB=t pgvector/pgvector:pg17 >/dev/null
for _ in $(seq 1 30); do docker exec paperloft-test-db pg_isready -q -h 127.0.0.1 -U t && break; sleep 1; done
: > "$LOG"
run() { # one job per group, each with its own database
  docker run --rm --network container:paperloft-test-db -e TEST_DB_NAME="t$1" -e FILES_DIR=/tmp/files -e JWT_SECRET=only-for-the-tests-0000000000000000 \
    -e DATABASE_URL=postgresql+asyncpg://t:t@127.0.0.1:5432/t notessync-api python -m pytest -q -p no:cacheprovider "${@:2}" > "$LOG.$1" 2>&1
}
mapfile -t files < <(ls tests/test_*.py)
pids=(); for g in 0 1 2 3; do
  group=(); for i in "${!files[@]}"; do [ $((i % 4)) = "$g" ] && group+=("${files[$i]}"); done
  run "$g" "${group[@]}" & pids+=($!)
done
bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done
cat "$LOG".[0-3] > "$LOG"; rm -f "$LOG".[0-3]
grep -E "^[0-9]+ (passed|failed)|^FAILED|^ERROR" "$LOG" || true
if [ "$bad" = 1 ]; then docker tag "notessync-api:before-$STAMP" notessync-api:latest; echo "Tests failed, not restarting. See $LOG on the server."; exit 1; fi

mkdir -p ~/backups
OUT=~/backups/notessync-db-$STAMP.sql.gz
(umask 077; docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB"' < /dev/null | gzip > "$OUT")
[ "$(gzip -dc "$OUT" | tail -5 | grep -c 'dump complete')" = 1 ] || { echo "The backup is not complete, not restarting."; exit 1; }
echo "Backup: $OUT · old image: notessync-api:before-$STAMP"

docker compose up -d 2>&1 | tail -1
want=$(docker image inspect -f '{{.Id}}' notessync-api); got=$(docker inspect -f '{{.Image}}' notessync-api-1)
[ "$want" = "$got" ] || { echo "The running container isn't the new build."; exit 1; }
for _ in $(seq 1 30); do
  h=$(curl -fsS -m 3 "http://127.0.0.1:$PORT/api/v1/health" 2>/dev/null || true)
  case "$h" in *version*) echo "$h"; exit 0;; esac
  sleep 2
done
echo "Paperloft isn't answering on port $PORT. See: docker logs notessync-api-1"; exit 1
REMOTE
