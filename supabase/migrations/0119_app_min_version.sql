-- 0119: the oldest Smile version that may still run (2026-12-10). One row;
-- everyone (phones, Frames, signed out too) may read it. Only raised on
-- purpose, when a server change can't stay compatible with older apps
-- (see memory feedback_backward-compatible-server). Null = no minimum.
create table if not exists app_config (
  id boolean primary key default true check (id),
  min_app_version text,
  updated_at timestamptz not null default now()
);
insert into app_config (id) values (true) on conflict do nothing;
alter table app_config enable row level security;
drop policy if exists app_config_read on app_config;
create policy app_config_read on app_config for select using (true);
grant select on app_config to anon, authenticated;
