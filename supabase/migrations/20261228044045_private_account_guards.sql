-- Restrictive policies keep these tables inaccessible even if a future client grant is added.
create policy no_client_safety on mosaic_private.account_safety as restrictive
 for all to authenticated,anon using (false) with check (false);
create policy no_client_devices on mosaic_private.device_sessions as restrictive
 for all to authenticated,anon using (false) with check (false);
