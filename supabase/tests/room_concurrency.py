"""Deterministic lock races on a disposable, local PostgreSQL database only."""

import os
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

import psycopg

DB_NAME = "mosaic_test"


def connect():
    host = os.environ.get("PGHOST", "")
    if (not host.startswith("/") or "," in host or os.environ.get("PGHOSTADDR")
            or os.environ.get("PGSERVICE") or os.environ.get("PGDATABASE") != DB_NAME):
        raise RuntimeError("Requires PGDATABASE=mosaic_test and a local PGHOST directory")
    conn = psycopg.connect(host=host, dbname=DB_NAME, autocommit=True, connect_timeout=5)
    if conn.execute("select inet_server_addr(), current_database()").fetchone() != (None, DB_NAME):
        conn.close()
        raise RuntimeError("Refusing to test outside a local disposable database")
    return conn


def as_user(conn, user):
    conn.execute("set local statement_timeout = '10s'")
    conn.execute("set local role authenticated")
    conn.execute("select set_config('request.jwt.claim.sub', %s, true)", (str(user),))


def race(admin, sql, first, second, expected):
    """Block the second operation on the first, then release the winning transaction."""
    with connect() as winner, connect() as contender, ThreadPoolExecutor(max_workers=1) as pool:
        def attempt():
            with contender.transaction():
                as_user(contender, second[0])
                contender.execute(sql, second[1])

        with winner.transaction():
            as_user(winner, first[0])
            winner.execute(sql, first[1])
            pending = pool.submit(attempt)
            deadline = time.monotonic() + 5
            while not admin.execute(
                "select %s = any(pg_blocking_pids(%s))",
                (winner.info.backend_pid, contender.info.backend_pid),
            ).fetchone()[0]:
                if pending.done() or time.monotonic() >= deadline:
                    raise AssertionError(f"No lock contention observed for {expected}")
                time.sleep(0.02)
        try:
            pending.result(timeout=11)
        except psycopg.errors.CheckViolation as exc:
            if exc.diag.message_primary != expected:
                raise
        else:
            raise AssertionError(f"Both writes succeeded despite {expected}")
        print(f"PASS {expected} under concurrent load")


def run():
    owner, member, guest, room = (uuid.uuid4() for _ in range(4))
    users = [owner, member, guest]
    with connect() as admin:
        with admin.transaction():
            for user in users:
                admin.execute("insert into auth.users(id) values(%s)", (user,))
                admin.execute(
                    "insert into public.profiles(id,username,display_name) values(%s,%s,'Race')",
                    (user, "race_" + user.hex[:16]),
                )
            admin.execute(
                "insert into public.rooms(id,owner_id,title,lifetime,capacity)"
                " values(%s,%s,'Race','permanent',2)", (room, owner),
            )
            admin.execute(
                "insert into public.room_members(room_id,user_id) values(%s,%s),(%s,%s)",
                (room, member, room, guest),
            )
            as_user(admin, owner)
            session = admin.execute("select public.start_room_session(%s)", (room,)).fetchone()[0]
            admin.execute("update public.room_settings set max_speakers=1 where room_id=%s", (room,))
            admin.execute("update public.playback_settings set queue_limit=1 where room_id=%s", (room,))
        try:
            race(admin, "select public.join_room_session(%s,%s)",
                 (member, (room, session)), (guest, (room, session)), "room_full")
            race(admin, "insert into public.media_queue(session_id,provider,media_id,requester_id)"
                 " values(%s,'audius','fixture',%s)",
                 (member, (session, member)), (owner, (session, owner)), "queue_full")
            race(admin, "select public.room_voice_action(%s,%s,'speak')",
                 (member, (session, member)), (owner, (session, owner)), "speaker_limit")
            counts = admin.execute(
                "select count(*), count(*) filter(where mic_granted),"
                " (select count(*) from public.media_queue where session_id=%s)"
                " from public.session_participants where session_id=%s", (session, session),
            ).fetchone()
            if counts != (2, 1, 1):
                raise AssertionError("Unexpected occupancy, speaker or queue count")
        finally:
            # Cross-connection tests need committed fixtures. Only remove generated IDs here.
            admin.execute("delete from auth.users where id=any(%s)", (users,))


if __name__ == "__main__":
    run()
