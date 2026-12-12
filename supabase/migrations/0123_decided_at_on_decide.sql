-- Deciding a request or invite stamps decided_at (2026-12-12): the apps
-- update only the status (e.g. ✓ on a join request), so decided_at stayed
-- empty. Set server-side so every app version gets it. Additive only.

create or replace function public.set_decided_at()
returns trigger
language plpgsql
as $$
begin
  if new.status is distinct from old.status and new.status <> 'pending' and new.decided_at is null then
    new.decided_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists set_decided_at on public.channel_membership_requests;
create trigger set_decided_at before update of status on public.channel_membership_requests
  for each row execute function public.set_decided_at();

drop trigger if exists set_decided_at on public.channel_share_requests;
create trigger set_decided_at before update of status on public.channel_share_requests
  for each row execute function public.set_decided_at();

drop trigger if exists set_decided_at on public.space_co_owner_invites;
create trigger set_decided_at before update of status on public.space_co_owner_invites
  for each row execute function public.set_decided_at();

drop trigger if exists set_decided_at on public.space_album_creator_invites;
create trigger set_decided_at before update of status on public.space_album_creator_invites
  for each row execute function public.set_decided_at();

drop trigger if exists set_decided_at on public.frame_admin_invites;
create trigger set_decided_at before update of status on public.frame_admin_invites
  for each row execute function public.set_decided_at();
