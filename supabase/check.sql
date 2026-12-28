-- Run in SQL Editor after applying the migrations. Expect all three flags true.
select
 (select count(*)=5 and bool_and(rowsecurity and not has_table_privilege('anon','public.'||tablename,'select'))
  from pg_tables where schemaname='public' and tablename in ('profiles','preferences','rooms','room_members','room_messages')) as rls_and_grants,
 (select count(*)=2 and bool_and(not public) from storage.buckets where id in ('avatars','room-files')) as private_buckets,
 exists(select from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='room_messages') as chat_publication;
