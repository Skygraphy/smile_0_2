-- When someone last opened Smile (decided 2026-12-11, "Admin nicht
-- erreichbar"): every app start upserts the phone's push token with
-- updated_at; a trigger copies that onto the profile, so the time survives
-- even when a dead token is pruned (an uninstalled app). health-check uses
-- it for Space admins: 60 days without Smile -> the others hear once.
-- Works with every app version (the token upsert is old). Additive only.
alter table profiles add column if not exists last_seen_at timestamptz;

create or replace function public.profile_seen_from_push_token()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update profiles set last_seen_at = new.updated_at
  where user_id = new.user_id and (last_seen_at is null or last_seen_at < new.updated_at);
  return new;
end;
$$;

drop trigger if exists on_push_token_seen on user_push_tokens;
create trigger on_push_token_seen after insert or update of updated_at on user_push_tokens
  for each row execute function public.profile_seen_from_push_token();

update profiles p set last_seen_at = t.seen
from (select user_id, max(updated_at) as seen from user_push_tokens group by user_id) t
where t.user_id = p.user_id and (p.last_seen_at is null or p.last_seen_at < t.seen);
