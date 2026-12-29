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
        hooks = Path("supabase/operations/prepare_dispatch.sql").read_text()
        conn.execute(hooks.replace("from pg_extension ", "from installed "))
        conn.execute("""
        begin;
        do $test$
        declare
          u uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); note uuid;
        begin
          if (select count(*) from pg_trigger where tgname in
            ('mosaic_dispatch_notification','mosaic_dispatch_revocation') and tgenabled='D')<>2
          then raise exception 'active on creation'; end if;
          if has_function_privilege('authenticated','mosaic_private.dispatch_event()','EXECUTE')
          then raise exception 'exposed dispatch'; end if;
          alter table public.notifications enable trigger mosaic_dispatch_notification;
          alter table mosaic_private.voice_leases enable trigger mosaic_dispatch_revocation;
          insert into vault.decrypted_secrets values('MOSAIC_WORKER_SECRET',gen_random_uuid()::text);
          insert into auth.users(id) values(u);
          insert into auth.sessions(id,user_id) values(sid,u);
          insert into public.profiles(id,display_name,username) values(u,'Fixture','fixture');
          insert into public.notifications(user_id,kind) values(u,'dm');
          if exists(select from net.http_request_queue) then raise exception 'sent without a device'; end if;
          insert into mosaic_private.push_bindings(session_id,device_token) values(sid,gen_random_uuid()::text);
          insert into public.notifications(user_id,kind) values(u,'dm') returning id into note;
          insert into mosaic_private.voice_leases(session_id,user_id,auth_session) values(gen_random_uuid(),u,sid);
          update mosaic_private.voice_leases set job_id=gen_random_uuid() where user_id=u;
          update mosaic_private.voice_leases set job_id=gen_random_uuid() where user_id=u;
          if (select count(*) from net.http_request_queue)<>2
           or not exists(select from net.http_request_queue where payload=jsonb_build_object('task','notify','notification_id',note))
           or not exists(select from net.http_request_queue where payload=jsonb_build_object('task','revoke'))
          then raise exception 'unexpected dispatch'; end if;
        end $test$;
        rollback;
        """)
        print("PASS private dispatch, device eligibility and one voice event per pending transition")


if __name__ == "__main__":
    run()
