-- Private staging bucket. No client access until membership policies are reviewed.
insert into storage.buckets (id, name, public) values ('room-files', 'room-files', false);
