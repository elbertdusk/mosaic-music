-- Keep private state inaccessible if a future migration adds broad grants.
create policy no_client_limits on mosaic_private.request_limits as restrictive
 for all to anon,authenticated using(false) with check(false);
create policy no_client_leases on mosaic_private.voice_leases as restrictive
 for all to anon,authenticated using(false) with check(false);
create policy no_client_push on mosaic_private.push_bindings as restrictive
 for all to anon,authenticated using(false) with check(false);
create policy no_client_reservations on mosaic_private.uploads as restrictive
 for all to anon,authenticated using(false) with check(false);
