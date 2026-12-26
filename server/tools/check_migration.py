"""Does migration 0007 (collections) leave every note exactly as it was? Run it on a COPY of a database.

    python tools/check_migration.py postgresql+asyncpg://user:pass@host:5432/copy --copy
    python tools/check_migration.py postgresql+asyncpg://…/empty_database --copy --fill 320

It takes a fingerprint of every row of every table at 0006, upgrades, compares, downgrades, compares,
upgrades again and compares, and leaves the database at 0007. `--fill` first makes a database at 0006
with made-up notes; it refuses one that has tables. It prints counts and yes or no, never a title, a
text or a name. Exit code 0 = everything the same.
"""
from __future__ import annotations

import argparse
import asyncio
import random
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from alembic import command
from alembic.config import Config
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncConnection, AsyncEngine, create_async_engine

SERVER = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(SERVER))
BEFORE, AFTER = "0006_accounts", "0007_collections"

Columns = dict[str, list[str]]
Rows = dict[str, dict[str, str]]


async def migrate(engine: AsyncEngine, how: str, to: str) -> None:
    config = Config(str(SERVER / "alembic.ini"))
    config.set_main_option("script_location", str(SERVER / "alembic"))

    def run(connection) -> None:  # type: ignore[no-untyped-def]
        config.attributes["connection"] = connection
        getattr(command, how)(config, to)

    async with engine.begin() as conn:
        await conn.run_sync(run)


async def revision(conn: AsyncConnection) -> str | None:
    if await conn.scalar(text("SELECT to_regclass('alembic_version')")) is None:
        return None
    return await conn.scalar(text("SELECT version_num FROM alembic_version"))


async def columns(conn: AsyncConnection) -> Columns:
    rows = await conn.execute(
        text(
            "SELECT c.table_name, c.column_name FROM information_schema.columns c "
            "JOIN information_schema.tables t USING (table_schema, table_name) "
            "WHERE c.table_schema = 'public' AND t.table_type = 'BASE TABLE' "
            "AND c.table_name <> 'alembic_version' ORDER BY 1, c.ordinal_position"
        )
    )
    out: Columns = {}
    for table, column in rows:
        out.setdefault(table, []).append(column)
    return out


async def schema(conn: AsyncConnection) -> list[str]:
    """Columns with type and default, indexes and constraints, to see that a downgrade is complete."""
    rows = await conn.execute(
        text(
            "SELECT table_name || '.' || column_name || ' ' || data_type || ' ' || is_nullable || ' ' "
            "|| coalesce(column_default, '') FROM information_schema.columns WHERE table_schema = 'public' "
            "UNION ALL SELECT indexdef FROM pg_indexes WHERE schemaname = 'public' "
            "UNION ALL SELECT conrelid::regclass || ' ' || conname || ' ' || pg_get_constraintdef(oid) "
            "FROM pg_constraint WHERE connamespace = 'public'::regnamespace ORDER BY 1"
        )
    )
    return [r[0] for r in rows]


async def fingerprint(conn: AsyncConnection, cols: Columns) -> Rows:
    """A hash of every row, over the columns the database had before."""
    out: Rows = {}
    for table, names in cols.items():
        listed = ", ".join(f'"{c}"' for c in names)
        name = "id::text" if "id" in names else "''"
        rows = await conn.execute(
            text(f'SELECT {name}, md5(ROW({listed})::text) FROM "{table}" ORDER BY 1, 2')  # noqa: S608
        )
        out[table] = {f"{r[0]}#{i if name == "''" else ''}": r[1] for i, r in enumerate(rows)}
    return out


class Report:
    def __init__(self) -> None:
        self.ok = True

    def say(self, question: str, yes: bool, detail: str = "") -> None:
        self.ok &= yes
        print(f"  {question:<58} {'yes' if yes else 'NO'}{f'  ({detail})' if detail else ''}")

    def same(self, before: Rows, after: Rows) -> None:
        for table in ("pages", "page_revisions", "workspaces", "files"):
            a, b = before.get(table, {}), after.get(table, {})
            changed = sum(1 for k in a.keys() | b.keys() if a.get(k) != b.get(k))
            self.say(f"every row of {table} the same", changed == 0, f"{len(b)} rows, {changed} differ")
        rest = [t for t in before if t not in ("pages", "page_revisions", "workspaces", "files")]
        bad = sum(before[t] != after.get(t) for t in rest)
        self.say("every other table the same", bad == 0, f"{len(rest)} tables, {bad} differ")


async def check(engine: AsyncEngine) -> bool:
    report = Report()
    async with engine.connect() as conn:
        at = await revision(conn)
        if at != BEFORE:
            print(f"This database is at {at or 'no version'}; the check starts at {BEFORE}.")
            return False
        cols = await columns(conn)
        shape = await schema(conn)
        before = await fingerprint(conn, cols)
        seq = await conn.scalar(text("SELECT last_value FROM page_seq"))
        pages = (
            await conn.execute(
                text(
                    "SELECT count(*) AS n, count(*) FILTER (WHERE parent_id IS NOT NULL) AS nested, "
                    "count(*) FILTER (WHERE workspace_id IS NOT NULL) AS placed, "
                    "count(*) FILTER (WHERE deleted_at IS NOT NULL AND NOT purged) AS trashed, "
                    "count(*) FILTER (WHERE purged) AS purged, count(cover) AS covers FROM pages"
                )
            )
        ).one()
    print(
        f"At {BEFORE}: {pages.n} pages ({pages.nested} nested, {pages.placed} in workspaces, "
        f"{pages.trashed} trashed, {pages.purged} purged, {pages.covers} with a cover), "
        f"{len(before['page_revisions'])} revisions, {len(before['workspaces'])} workspaces, "
        f"{len(before['files'])} files, {len(before['api_tokens'])} keys"
    )

    async def compare(title: str, upgraded: bool) -> None:
        print(title)
        async with engine.connect() as conn:
            report.same(before, await fingerprint(conn, cols))
            now = await conn.scalar(text("SELECT last_value FROM page_seq"))
            report.say("sync counter untouched (no app pulls again)", now == seq)
            if not upgraded:
                report.say("tables, indexes and rules as before", await schema(conn) == shape)
                return
            odd = await conn.scalar(
                text(
                    "SELECT (SELECT count(*) FROM workspaces WHERE kind <> 'own' OR app_name IS NOT NULL "
                    "OR color IS NOT NULL OR cover IS NOT NULL) + (SELECT count(*) FROM api_tokens "
                    "WHERE app_name IS NOT NULL) + (SELECT count(*) FROM page_revisions "
                    "WHERE token_id IS NOT NULL OR app_name IS NOT NULL)"
                )
            )
            report.say("workspaces are 'own', keys and history name no app", odd == 0, f"{odd} odd rows")

    await migrate(engine, "upgrade", AFTER)
    await compare("After the upgrade", True)
    await migrate(engine, "downgrade", BEFORE)
    await compare("After the downgrade", False)
    await migrate(engine, "upgrade", AFTER)
    await compare("After upgrading again", True)
    print("Everything the same: " + ("yes" if report.ok else "NO"))
    return report.ok


# --- made-up notes ------------------------------------------------------------------------------


async def fill(engine: AsyncEngine, count: int) -> None:
    async with engine.connect() as conn:
        if await columns(conn):
            raise SystemExit("--fill wants an empty database; this one has tables.")
    await migrate(engine, "upgrade", BEFORE)
    rnd = random.Random(7)
    start = datetime(2026, 11, 1, tzinfo=timezone.utc)
    uid = lambda: uuid.UUID(int=rnd.getrandbits(128), version=4)  # noqa: E731

    async def insert(conn: AsyncConnection, table: str, rows: list[dict]) -> None:
        names = list(rows[0])
        marks = ", ".join(f":{n}" for n in names)
        await conn.execute(text(f"INSERT INTO {table} ({', '.join(names)}) VALUES ({marks})"), rows)  # noqa: S608

    async with engine.begin() as conn:
        users = [uid(), uid()]
        await insert(conn, "users", [
            {"id": u, "username": f"demo{i}", "password_hash": "x", "created_at": start, "is_owner": i == 0}
            for i, u in enumerate(users)
        ])
        seq = 0

        def step() -> int:
            nonlocal seq
            seq += 1
            return seq

        spaces = [
            {"id": uid(), "user_id": users[0], "name": "" if i == 7 else f"Space {i}", "icon": rnd.choice([None, "🌿"]),
             "sort_order": i * 1024.0, "created_at": start, "updated_at": start, "purged": i == 7, "rev": 1 + i, "seq": step()}
            for i in range(8)
        ]
        await insert(conn, "workspaces", spaces)
        files = [
            {"id": uid(), "user_id": users[0], "filename": f"f{i}.png", "mime_type": "image/png", "size": i, "sha256": "0" * 64, "created_at": start}
            for i in range(12)
        ]
        await insert(conn, "files", files)
        tokens = [
            {"id": uid(), "user_id": users[0], "name": f"Key {i}", "token_hash": f"h{i}", "created_at": start} for i in range(4)
        ]
        await insert(conn, "api_tokens", tokens)
        pages: list[dict] = []
        revisions: list[dict] = []
        for i in range(count):
            owner = users[1] if i % 25 == 24 else users[0]
            above = [p for p in pages if p["user_id"] == owner and not p["purged"]]
            parent = rnd.choice(above) if above and rnd.random() < 0.45 else None
            purged = i % 40 == 39
            cover = rnd.choice([None, None, "preset:dusk", "preset:tiles", f"nsfile://{rnd.choice(files)['id']}#y=30"])
            space = parent["workspace_id"] if parent else rnd.choice([None, None, rnd.choice(spaces[:7])["id"]])
            made = start + timedelta(minutes=i, milliseconds=i)
            page = {
                "id": uid(), "user_id": owner, "parent_id": parent["id"] if parent and not purged else None,
                "workspace_id": None if purged or owner != users[0] else space,
                "title": "" if purged else f"Page {i} “ü” 💡", "icon": rnd.choice([None, "📄", "🧾"]), "cover": None if purged else cover,
                "content": "" if purged else f"# Head {i}\n\n" + "Some *text*, with 'quotes' and \\slashes.\n" * rnd.randint(0, 30),
                "sort_order": 1024.0 * i + rnd.random(), "is_favorite": i % 11 == 0, "created_at": made,
                "updated_at": made + timedelta(days=rnd.random() * 20),
                "deleted_at": made + timedelta(days=21) if purged or i % 13 == 5 else None, "purged": purged,
                "rev": rnd.randint(1, 5), "seq": step(),
            }
            pages.append(page)
            for rev in range(1, page["rev"] + 1):
                fields = {k: v for k, v in page.items() if k not in ("id", "rev", "created_at", "updated_at")}
                revisions.append(
                    {**fields, "id": uid(), "page_id": page["id"], "rev": rev, "page_created_at": made, "page_updated_at": page["updated_at"],
                     "content": page["content"][: rev * 200], "device_id": rnd.choice([None, uid()]),
                     "source": rnd.choice(["app", "app", "mcp", "ai", "api"]), "created_at": made}
                )
        await insert(conn, "pages", pages)
        await insert(conn, "page_revisions", revisions)
        await conn.execute(text("SELECT setval('page_seq', :n)"), {"n": seq})


async def main() -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("database", help="postgresql+asyncpg://user:password@host:port/name of a COPY")
    parser.add_argument("--copy", action="store_true", help="say that this is a copy, not the live database")
    parser.add_argument("--fill", type=int, metavar="PAGES", help="fill an empty database with made-up notes first")
    args = parser.parse_args()
    if not args.copy:
        print("This upgrades and downgrades the database. Make a copy, then say so with --copy.")
        return 2
    url = args.database
    if url.startswith("postgresql://"):
        url = url.replace("postgresql://", "postgresql+asyncpg://", 1)
    engine = create_async_engine(url)
    try:
        if args.fill:
            await fill(engine, args.fill)
        return 0 if await check(engine) else 1
    except Exception as exc:  # noqa: BLE001  A database error quotes rows, so only its kind is shown.
        print(f"Stopped by {type(exc).__name__}. Its text is left out because it may quote notes.")
        return 1
    finally:
        await engine.dispose()


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
