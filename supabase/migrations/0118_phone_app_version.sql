-- 0118: phones report which Smile version they run (2026-12-10), like Frames
-- already do through their heartbeat (frames.app_version). Additive only:
-- older apps keep upserting their token without these columns, which then
-- stay null ("unknown, older than 0.0.22").
alter table user_push_tokens add column if not exists app_version text;
alter table user_push_tokens add column if not exists app_build integer;
