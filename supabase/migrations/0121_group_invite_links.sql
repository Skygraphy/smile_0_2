-- Group invite links (decided 2026-12-11, "Link für mehrere"): one link
-- for e.g. the family chat. Anyone may use it for 7 days; each person who
-- does asks to join and an album manager confirms (Neuigkeiten). A request
-- remembers which link it came through, so the album info can show
-- "2 warten auf dich" per link. Links can be withdrawn (revoked_at).
-- Additive only.
alter table invite_codes add column if not exists group_link boolean not null default false;
alter table channel_membership_requests add column if not exists invite_code_id uuid references invite_codes(id) on delete set null;
