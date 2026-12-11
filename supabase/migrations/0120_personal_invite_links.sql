-- Personal invite links (decided 2026-12-11, "Einladen vereinfachen"):
-- "Link schicken" makes a new code for exactly one person. It is valid
-- for 7 days, and whoever redeems it first is in the album at once (no
-- admin approval); anyone after them reads "schon verwendet".
-- Additive only: existing codes keep single_use = false and work as before.
alter table invite_codes add column if not exists single_use boolean not null default false;
alter table invite_codes add column if not exists used_by uuid references auth.users(id) on delete set null;
alter table invite_codes add column if not exists used_at timestamptz;
