# Paperloft Sync Server

Sync, search, AI, MCP and the web app for Paperloft. Open `http://<server>:8800/app/` to write in the browser.

## Stack

- Python 3.13, FastAPI, Uvicorn
- PostgreSQL 17 with `pgvector`, `pg_trgm`, `unaccent`
- SQLAlchemy 2 (async) + `asyncpg`, Alembic
- Argon2id (`argon2-cffi`), HS256 JWT (`PyJWT`), three-way line merge (`merge3`)

## Configuration

Copy `.env.example` to `.env` and fill in secrets:

```bash
cd server
cp .env.example .env
```

Key settings in `server/.env`:

| Variable | Purpose | Default / Example |
|---|---|---|
| `POSTGRES_USER` | Postgres superuser/app user for Compose `db` | `notessync` |
| `POSTGRES_PASSWORD` | Postgres password (set a strong random value) | — |
| `POSTGRES_DB` | Primary database name | `notessync` |
| `DATABASE_URL` | Async SQLAlchemy connection string | `postgresql+asyncpg://notessync:<pw>@127.0.0.1:5433/notessync` |
| `JWT_SECRET` | HS256 signing secret (`openssl rand -hex 32`) | — |
| `ALLOW_REGISTRATION` | Allow anyone to call `/api/v1/auth/register` (`false` still allows the very first user) | `false` |
| `ACCESS_TOKEN_TTL` | Access JWT lifetime in seconds | `3600` |
| `REFRESH_TOKEN_TTL_DAYS` | Refresh token lifetime in days | `90` |
| `WEB_SESSION_TTL_DAYS` | How long an unused browser stays signed in | `30` |
| `ACCOUNT_LINK_TTL_DAYS` | How long an invite or password-reset link works | `7` |
| `OLLAMA_URL` | Ollama base URL (checked by `/api/v1/health`) | `http://127.0.0.1:11434` |
| `EMBED_MODEL` | Embedding model name for Part 2 | `bge-m3` |
| `LLM_MODEL` | LLM model name for Part 2 | `qwen2.5:7b` |
| `PORT` | HTTP listen port | `8800` |
| `LOG_LEVEL` | Python logging level (`DEBUG`, `INFO`, `WARNING`, `ERROR`) | `INFO` |

## Running with Docker Compose

Start PostgreSQL and the API server (Alembic migrations run automatically on startup):

```bash
cd server
docker compose up -d --build
```

Verify health:

```bash
curl http://127.0.0.1:8800/api/v1/health
```

Expected output:

```json
{"status":"ok","version":"0.9.0","db":true,"ollama":true}
```

View logs:

```bash
docker compose logs -f api
```

## Deploying to Another Machine

`./deploy.sh <ssh-host>` copies this folder over SSH, builds, runs the tests in the new image against a
throwaway database, backs up the real one to `~/backups`, tags the old image and restarts. If a test
fails, nothing restarts. The machine's own `.env` is kept.

## Creating the First User & API Tokens

The first account you make at `/app/` becomes the owner. From then on, new people need an invite link:
Settings → People. The owner also makes password-reset links there.

With `ALLOW_REGISTRATION=false`, either:

1. Register the first user via `POST /api/v1/auth/register` (allowed automatically when the database has zero users), **or**
2. Use the server CLI inside the `api` container:

```bash
# Interactive password prompt
docker compose exec api python -m app.cli create-user alice

# Non-interactive via stdin
printf '%s\n' 'my-strong-password' | docker compose exec -T api python -m app.cli create-user alice --password-stdin
```

### CLI Reference

Run commands inside the running `api` container (`cd server`):

```bash
# Create a user
docker compose exec api python -m app.cli create-user <username> [--password-stdin]

# Create a personal API token (nsk_...) for scripts or MCP
docker compose exec api python -m app.cli create-token <username> "Claude on Mac"

# The same for one app: pages it writes go into that app's collection
docker compose exec api python -m app.cli create-token <username> "Drafts" --app "Hookmill"

# Enqueue unindexed pages into index_queue (or all non-purged pages with --all)
docker compose exec api python -m app.cli reindex [--all]
```

## Backing Up and Restoring (`pg_dump`)

Postgres is exposed only on `127.0.0.1:5433` and persists data in the `notessync_pgdata` volume.

Back up to a compressed custom-format dump:

```bash
cd server
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > notessync_$(date +%Y%m%d_%H%M%S).dump
```

Restore from a dump into a running `db` container:

```bash
docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' < notessync_backup.dump
```

## Checking the 0.9.0 migration on a copy

Migration `0007_collections` only adds columns. To see that on your own notes, restore a backup into a
second, throwaway database and run the check there. It compares every row before and after, prints only
counts, and refuses to run without `--copy`:

```bash
docker compose exec api python tools/check_migration.py postgresql+asyncpg://<user>:<password>@127.0.0.1:5433/<copy> --copy
```

## Running Tests

Tests run against a separate `notessync_test` database on the Compose `db` service (created automatically by `tests/conftest.py`):

```bash
cd server
docker compose exec api python -m pytest
```

The web app's tests: `node --test web-tests/core.test.mjs` needs nothing else. `web-tests/app.test.mjs`
drives a real browser against a throwaway server filled by `web-tests/seed.mjs`; its first lines say how.
Never point either at a server with real notes.
