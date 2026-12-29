"""Exercise the optional schedule SQL with in-memory stand-ins on the fresh CI cluster only."""
from pathlib import Path

import psycopg


def run():
    with psycopg.connect(autocommit=True) as conn:
        if conn.execute("select inet_server_addr(),current_database()").fetchone() != (None, "mosaic_test"):
            raise RuntimeError("Expected a local test cluster")
        conn.execute("""
        create schema cron;
        create schema vault;
        create schema net;
        create table cron.job(jobid bigint generated always as identity,jobname text,command text,active boolean default true);
        create function cron.schedule(text,text,text) returns bigint language sql as $$
          insert into cron.job(jobname,command) values($1,$3) returning jobid
        $$;
        create function cron.alter_job(bigint,active boolean) returns void language sql as $$
          update cron.job set active=$2 where jobid=$1
        $$;
        create table vault.decrypted_secrets(name text,decrypted_secret text);
        create table net.http_request_queue(payload jsonb);
        create function net.http_post(url text,headers jsonb,body jsonb,timeout_milliseconds integer)
        returns void language sql as $$ insert into net.http_request_queue values(body) $$;
        """)
        source = Path("supabase/operations/prepare_schedules.sql").read_text()
        try:
            conn.execute(source)
        except psycopg.errors.RaiseException as exc:
            conn.execute("rollback")
            if exc.diag.message_primary != "Required scheduler services are unavailable":
                raise
        else:
            raise AssertionError("Missing scheduler extensions were accepted")
        # Simulate discovery of the three extensions without installing them or making HTTP calls.
        conn.execute("create temp table installed(extname text)")
        conn.execute("insert into installed values('pg_cron'),('pg_net'),('supabase_vault')")
        script = source.replace("from pg_extension ", "from installed ")
        conn.execute(script)
        rows = conn.execute("select command,active from cron.job").fetchall()
        if len(rows) != 3 or any(active for _, active in rows):
            raise AssertionError("Expected three inactive schedules")
        for command, _ in rows:
            conn.execute(command)
        if conn.execute("select count(*) from net.http_request_queue").fetchone()[0]:
            raise AssertionError("Unexpected queued call")
        try:
            conn.execute(script)
        except psycopg.errors.RaiseException as exc:
            conn.execute("rollback")
            if not exc.diag.message_primary.startswith("Existing Mosaic schedule"):
                raise
        else:
            raise AssertionError("Existing schedules were overwritten")
        print("PASS inactive schedules, empty queues, missing extensions and duplicate guard")


if __name__ == "__main__":
    run()
