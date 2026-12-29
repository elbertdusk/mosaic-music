#!/usr/bin/env bash
# Create a disposable PostgreSQL cluster. Never connect to a configured database.
set -euo pipefail
cd "$(dirname "$0")/../.."
bin=${PGBIN:-$(pg_config --bindir)}
if [[ "$("$bin/postgres" --version)" != "postgres (PostgreSQL) 17.12"* ]]; then
  echo "Set PGBIN to your PostgreSQL 17.12 bin directory." >&2
  exit 1
fi
for name in "${!PG@}"; do unset "$name"; done
export PGDATABASE=mosaic_test PGPORT=5432
PGUSER=$(id -un)
PGHOST=$(mktemp -d "${TMPDIR:-/tmp}/mosaic-pg.XXXXXXXX")
export PGUSER PGHOST PGDATA="$PGHOST/data"
cleanup() {
  if [[ -f "$PGDATA/postmaster.pid" ]]; then
    "$bin/pg_ctl" -D "$PGDATA" -w -m fast stop || return 1
  fi
  # The path is created by mktemp above, never inherited from the caller.
  python3 -c 'import os, shutil; shutil.rmtree(os.environ["PGHOST"])'
}
trap cleanup EXIT

"$bin/initdb" -D "$PGDATA" --auth-local=peer --auth-host=reject --locale=C -E UTF8 >/dev/null
cat >> "$PGDATA/postgresql.conf" <<'CONFIG'
listen_addresses = ''
unix_socket_directories = '..'
wal_level = logical
CONFIG
"$bin/pg_ctl" -D "$PGDATA" -w -l "$PGHOST/postgres.log" start

python3 - <<'PY'
from pathlib import Path

import psycopg

with psycopg.connect(dbname="postgres", autocommit=True) as conn:
    if conn.execute("select inet_server_addr()").fetchone()[0] is not None:
        raise RuntimeError("Expected a local Unix socket")
    conn.execute("create database mosaic_test")

with psycopg.connect(autocommit=True) as conn:
    conn.execute(Path("tools/database/bootstrap.sql").read_text())
    for path in sorted(Path("supabase/migrations").glob("*.sql")):
        conn.execute(path.read_text())
        print("Applied to disposable cluster", path.name)
    if not all(conn.execute(Path("supabase/check.sql").read_text()).fetchone()):
        raise RuntimeError("Database checks failed")
    for path in sorted(Path("supabase/tests").glob("*.sql")):
        conn.execute(path.read_text())
        if conn.info.transaction_status != psycopg.pq.TransactionStatus.IDLE:
            raise RuntimeError(f"Open transaction after {path}")
        if conn.execute("select exists(select from auth.users)").fetchone()[0]:
            raise RuntimeError(f"Leaked auth fixture after {path}")
        print("PASS", path.name)
PY
python3 supabase/tests/room_concurrency.py
python3 tools/database/test_schedules.py
