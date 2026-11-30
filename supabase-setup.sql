-- Folio sync: Supabase is only a temporary mailbox.
-- The apps delete every row and file as soon as the receiving device has saved it.
-- Run this once in Supabase: SQL Editor > New query > paste > Run.

-- Your devices (just an id and a name, so each app knows where to address changes)
create table if not exists public.devices (
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  device_id  text not null,
  name       text,
  created_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

-- Changes waiting to be picked up. One row per change per receiving device.
create table if not exists public.sync_events (
  seq         bigint generated always as identity primary key,
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  from_device text not null,
  to_device   text not null,
  kind        text not null,
  op          text not null check (op in ('put', 'del')),
  entity_id   text not null,
  payload     jsonb,
  file_path   text,
  created_at  timestamptz not null default now()
);
create index if not exists sync_events_inbox on public.sync_events (user_id, to_device, seq);

-- Only you can see or change your own rows
alter table public.devices     enable row level security;
alter table public.sync_events enable row level security;

drop policy if exists "own devices" on public.devices;
create policy "own devices" on public.devices
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "own events" on public.sync_events;
create policy "own events" on public.sync_events
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- A private bucket for attachments that are on their way to another device
insert into storage.buckets (id, name, public) values ('buffer', 'buffer', false)
on conflict (id) do nothing;

drop policy if exists "own buffer files" on storage.objects;
create policy "own buffer files" on storage.objects
  for all to authenticated
  using      (bucket_id = 'buffer' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'buffer' and (storage.foldername(name))[1] = auth.uid()::text);

-- OPTIONAL safety net: delete changes nobody picked up after 30 days (for example for a phone you stopped using).
-- It needs the pg_cron extension (Database > Extensions). Leave it out if you would rather never lose a waiting change.
-- select cron.schedule('folio-empty-buffer', '0 4 * * *',
--   $$ delete from public.sync_events where created_at < now() - interval '30 days' $$);
