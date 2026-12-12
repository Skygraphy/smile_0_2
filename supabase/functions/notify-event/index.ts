// Human-facing notifications raised by the DATABASE itself (emit_event(),
// migrations/0046_share_owner_revoke_and_events.sql) -- the visible
// counterpart of sync-fanout's silent sync. Triggers see every write path,
// so an event can't be missed just because the app that caused it was
// closed right afterwards.
//
// Called only by pg_net; deployed with --no-verify-jwt and authenticated by
// the same shared secret as sync-fanout.
//
// Kinds:
// - co_owner_added {space_id, user_id}: a household with shares gained a
//   co-owner, who now also sees every channel shared into it. Tell each of
//   those channels' own side (decision 2026-09-29: a share belongs to the
//   whole household, but its owner must learn who joins).
// - share_ended {channel_id, space_id, actor_id}: tell the side that did
//   NOT end it.
// - request_decided {table, id, actor_id}: a membership request/invite, a
//   share request/invite or a co-owner invite was accepted or declined --
//   tell the other side (for an invite: everyone who manages the channel's
//   Space, not only its Administrator). Raised by a trigger (0050), so it
//   arrives even if the deciding app was closed right afterwards.
// - trashed / restored {kind: channel|space, id, actor_id}: a Channel or a
//   whole Space went into the 30-day trash (or came back) -- tell everyone
//   who could see it (decision 2026-09-29: nothing vanishes unannounced).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { jsonResponse } from "../_shared/cors.ts";
import { fetchProfilesByUserId } from "../_shared/profiles.ts";
import { pushNotificationToUsers } from "../_shared/push-users.ts";
import type { PushTexts } from "../_shared/push-texts.ts";
import { spaceManagerIds } from "../_shared/space-access.ts";
import { purgeAfter } from "../_shared/trash.ts";
import { announceReadyPhoto } from "../_shared/media-fanout.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const syncSecret = Deno.env.get("SYNC_FANOUT_SECRET") ?? "";

// deno-lint-ignore no-explicit-any
type Admin = any;

Deno.serve(async (req) => {
  if (req.method !== "POST") return jsonResponse({ error: "method_not_allowed" }, 405);
  if (!syncSecret || req.headers.get("x-sync-secret") !== syncSecret) {
    return jsonResponse({ error: "unauthorized" }, 401);
  }

  // deno-lint-ignore no-explicit-any
  let body: { kind: string; payload: Record<string, any> };
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400);
  }

  const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey);
  try {
    if (body.kind === "co_owner_added") {
      await coOwnerAdded(supabaseAdmin, body.payload.space_id!, body.payload.user_id!);
    } else if (body.kind === "request_decided") {
      await requestDecided(supabaseAdmin, body.payload.table!, body.payload.id!, body.payload.actor_id ?? null);
    } else if (body.kind === "trashed" || body.kind === "restored") {
      await trashChanged(
        supabaseAdmin,
        body.kind,
        body.payload.kind as "channel" | "space",
        body.payload.id!,
        body.payload.actor_id ?? null,
      );
    } else if (body.kind === "share_ended") {
      await shareEnded(supabaseAdmin, body.payload.channel_id!, body.payload.space_id!, body.payload.actor_id ?? null);
    } else if (body.kind === "request_created") {
      await requestCreated(supabaseAdmin, body.payload.table!, body.payload.id!);
    } else if (body.kind === "member_removed") {
      await memberRemoved(supabaseAdmin, body.payload.channel_id!, body.payload.user_id!, body.payload.actor_id ?? null);
    } else if (body.kind === "co_admin_removed") {
      await coAdminRemoved(supabaseAdmin, body.payload.space_id!, body.payload.user_id!, body.payload.actor_id ?? null);
    } else if (body.kind === "frame_changed") {
      await frameChanged(supabaseAdmin, body.payload);
    } else if (body.kind === "frame_album_removed") {
      await frameAlbumRemoved(supabaseAdmin, body.payload.frame_id!, body.payload.channel_id!, body.payload.actor_id ?? null);
    } else if (body.kind === "album_created") {
      await albumCreated(supabaseAdmin, body.payload.channel_id!, body.payload.actor_id ?? null);
    } else if (body.kind === "album_right_changed") {
      await albumRightChanged(supabaseAdmin, body.payload);
    } else if (body.kind === "proposal_decided") {
      await proposalDecided(supabaseAdmin, body.payload);
    } else if (body.kind === "album_creator_decided") {
      await albumCreatorDecided(supabaseAdmin, body.payload);
    } else if (body.kind === "album_renamed") {
      await albumRenamed(supabaseAdmin, body.payload);
    } else if (body.kind === "space_renamed") {
      await spaceRenamed(supabaseAdmin, body.payload);
    } else if (body.kind === "picture_changed") {
      await pictureChanged(supabaseAdmin, body.payload);
    } else if (body.kind === "media_ready") {
      // Photos the phone put in directly (migrations/0071): the same "new
      // photo(s)" push as after an upload through complete-upload.
      await announceReadyPhoto(supabaseAdmin, body.payload.media_item_id, body.payload.channel_id);
    } else {
      return jsonResponse({ error: "unknown_kind" }, 400);
    }
  } catch (err) {
    return jsonResponse({ error: "failed", detail: String(err) }, 500);
  }
  return jsonResponse({ status: "ok" });
});

/** Null when unknown -- the catalog says "Jemand" in the recipient's language. */
async function displayName(supabaseAdmin: Admin, userId: string): Promise<string | null> {
  const profiles = await fetchProfilesByUserId(supabaseAdmin, [userId]);
  return profiles.get(userId)?.display_name ?? null;
}

async function coOwnerAdded(supabaseAdmin: Admin, spaceId: string, userId: string) {
  const [{ data: space }, { data: shares }, name] = await Promise.all([
    supabaseAdmin.from("spaces").select("name").eq("id", spaceId).maybeSingle(),
    supabaseAdmin.from("channel_shares").select("channel_id, channels(name, space_id)").eq("space_id", spaceId),
    displayName(supabaseAdmin, userId),
  ]);
  if (!space) return;
  for (const share of shares ?? []) {
    // deno-lint-ignore no-explicit-any
    const channel = share.channels as any;
    if (!channel) continue;
    const recipients = (await spaceManagerIds(supabaseAdmin, channel.space_id)).filter((id) => id !== userId);
    await pushNotificationToUsers(
      supabaseAdmin,
      recipients,
      (t) => t.shareAudienceChanged({ name, space: space.name, album: channel.name }),
      { type: "share_audience_changed", channel_id: share.channel_id as string, channel_name: channel.name as string },
    );
  }
}

async function shareEnded(supabaseAdmin: Admin, channelId: string, viewingSpaceId: string, actorId: string | null) {
  const [{ data: channel }, { data: viewingSpace }] = await Promise.all([
    // The explicit FK hint is required: channels reaches spaces both
    // directly and through channel_shares, and a bare spaces(...) embed is
    // ambiguous (PGRST201) -- it failed silently here, so no "share ended"
    // notification was ever sent (found in the 2026-10-01 live test).
    supabaseAdmin.from("channels").select("name, space_id").eq("id", channelId).maybeSingle(),
    supabaseAdmin.from("spaces").select("name").eq("id", viewingSpaceId).maybeSingle(),
  ]);
  if (!channel || !viewingSpace) return;
  const homeManagers = await spaceManagerIds(supabaseAdmin, channel.space_id as string);
  const viewingManagers = await spaceManagerIds(supabaseAdmin, viewingSpaceId);
  const endedByHomeSide = actorId !== null && homeManagers.includes(actorId);
  // Name the PERSON who ended it, not their household (user feedback).
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const notification = (t: PushTexts) => t.shareEnded({ actor, album: channel.name, space: viewingSpace.name });

  if (endedByHomeSide) {
    await pushNotificationToUsers(
      supabaseAdmin,
      viewingManagers.filter((id) => id !== actorId),
      notification,
      { type: "share_ended_for_viewer" },
    );
  } else {
    await pushNotificationToUsers(
      supabaseAdmin,
      homeManagers.filter((id) => id !== actorId),
      notification,
      { type: "share_ended_for_owner", channel_id: channelId, channel_name: channel.name as string },
    );
  }
}

/** Everyone who can see this channel -- the same audience the silent sync uses (0041). */
async function channelAudience(supabaseAdmin: Admin, channelId: string): Promise<string[]> {
  const { data } = await supabaseAdmin.rpc("sync_channel_audience", { check_channel_id: channelId });
  return (data ?? []) as string[];
}

async function trashChanged(
  supabaseAdmin: Admin,
  event: "trashed" | "restored",
  kind: "channel" | "space",
  id: string,
  actorId: string | null,
) {
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  let name: string;
  let deletedAt: string | null;
  const recipients = new Set<string>();
  // Who can undo it: the Space's Admin and Co-Admins (2026-12-12).
  let managers: string[] = [];

  if (kind === "channel") {
    const { data: channel } = await supabaseAdmin.from("channels").select("name, deleted_at, space_id").eq("id", id).maybeSingle();
    if (!channel) return;
    name = channel.name as string;
    deletedAt = channel.deleted_at as string | null;
    managers = await spaceManagerIds(supabaseAdmin, channel.space_id as string);
    for (const u of await channelAudience(supabaseAdmin, id)) recipients.add(u);
  } else {
    const { data: space } = await supabaseAdmin.from("spaces").select("name, deleted_at").eq("id", id).maybeSingle();
    if (!space) return;
    name = space.name as string;
    deletedAt = space.deleted_at as string | null;
    managers = await spaceManagerIds(supabaseAdmin, id);
    for (const u of managers) recipients.add(u);
    const { data: channels } = await supabaseAdmin.from("channels").select("id").eq("space_id", id);
    for (const c of channels ?? []) {
      for (const u of await channelAudience(supabaseAdmin, c.id as string)) recipients.add(u);
    }
  }
  if (actorId) recipients.delete(actorId);

  const notification = (canRestore: boolean) => (t: PushTexts) =>
    event === "trashed"
      ? t.trashed({ actor, kind, name, purgeAt: deletedAt ? purgeAfter(deletedAt) : null, canRestore })
      : t.restored({ actor, kind, name });
  const canUndo = [...recipients].filter((u) => managers.includes(u));
  const others = [...recipients].filter((u) => !managers.includes(u));
  if (canUndo.length > 0) await pushNotificationToUsers(supabaseAdmin, canUndo, notification(true), { type: `${kind}_${event}` });
  if (others.length > 0) await pushNotificationToUsers(supabaseAdmin, others, notification(false), { type: `${kind}_${event}` });
}

async function requestDecided(supabaseAdmin: Admin, table: string, id: string, actorId: string | null) {
  if (table === "space_co_owner_invites") {
    const { data: row } = await supabaseAdmin
      .from("space_co_owner_invites").select("space_id, invitee_user_id, status").eq("id", id).maybeSingle();
    if (!row || row.status === "pending") return;
    const { data: space } = await supabaseAdmin.from("spaces").select("name, owner_id").eq("id", row.space_id).maybeSingle();
    if (!space) return;
    const name = await displayName(supabaseAdmin, row.invitee_user_id as string);
    await pushNotificationToUsers(
      supabaseAdmin,
      [space.owner_id as string].filter((u) => u !== actorId),
      (t) => t.coAdminInviteDecided({ name, space: space.name, accepted: row.status === "accepted" }),
      { type: "space_co_owner_invite_decided", space_id: row.space_id as string, space_name: space.name as string, person_name: name ?? "" },
    );
    return;
  }

  const isShare = table === "channel_share_requests";
  const { data: row } = await supabaseAdmin
    .from(table)
    .select(isShare ? "channel_id, target_user_id, direction, status" : "channel_id, user_id, direction, status")
    .eq("id", id)
    .maybeSingle();
  if (!row || row.status === "pending") return;
  const personId = (isShare ? row.target_user_id : row.user_id) as string;
  const { data: channel } = await supabaseAdmin.from("channels").select("name, space_id").eq("id", row.channel_id).maybeSingle();
  if (!channel) return;
  const accepted = row.status === "accepted";
  const data = { channel_id: row.channel_id as string, channel_name: channel.name as string };

  if (row.direction === "invite") {
    // The invited person decided -- tell everyone who manages the channel.
    const name = await displayName(supabaseAdmin, personId);
    const managers = (await spaceManagerIds(supabaseAdmin, channel.space_id as string)).filter((u) => u !== actorId);
    await pushNotificationToUsers(
      supabaseAdmin,
      managers,
      (t) => t.inviteDecided({ name, album: channel.name, share: isShare, accepted }),
      { type: isShare ? "share_invite_decided" : "membership_invite_decided", ...data, person_name: name ?? "" },
    );
  } else {
    // A manager decided the person's own request -- tell that person.
    await pushNotificationToUsers(
      supabaseAdmin,
      [personId].filter((u) => u !== actorId),
      (t) => t.requestDecided({ album: channel.name, share: isShare, accepted }),
      { type: isShare ? "share_request_decided" : "membership_request_decided", ...data },
    );
  }
}

/** Someone asked to join an album, or to see it with their own Space
 * (migrations/0057) -- everyone who can decide it hears about it. */
async function requestCreated(supabaseAdmin: Admin, table: string, id: string) {
  const isShare = table === "channel_share_requests";
  const { data: row } = await supabaseAdmin
    .from(table)
    .select(isShare ? "channel_id, target_user_id, status" : "channel_id, user_id, status")
    .eq("id", id)
    .maybeSingle();
  if (!row || row.status !== "pending") return;
  const requesterId = (isShare ? row.target_user_id : row.user_id) as string;
  const { data: channel } = await supabaseAdmin.from("channels").select("name, space_id").eq("id", row.channel_id).maybeSingle();
  if (!channel) return;
  const name = await displayName(supabaseAdmin, requesterId);
  const managers = (await spaceManagerIds(supabaseAdmin, channel.space_id as string)).filter((u) => u !== requesterId);
  await pushNotificationToUsers(
    supabaseAdmin,
    managers,
    (t) => t.requestCreated({ name, album: channel.name, share: isShare }),
    { type: "request_created", channel_id: row.channel_id as string, channel_name: channel.name as string, person_name: name ?? "" },
  );
}

/** A person is no longer a member of an album (migrations/0057): left on
 * their own -> the managers hear it; removed by a manager -> they do. */
async function memberRemoved(supabaseAdmin: Admin, channelId: string, userId: string, actorId: string | null) {
  const { data: channel } = await supabaseAdmin.from("channels").select("name, space_id").eq("id", channelId).maybeSingle();
  if (!channel) return;
  const data = { channel_id: channelId, channel_name: channel.name as string };
  if (actorId === userId) {
    const name = await displayName(supabaseAdmin, userId);
    const managers = (await spaceManagerIds(supabaseAdmin, channel.space_id as string)).filter((u) => u !== userId);
    await pushNotificationToUsers(
      supabaseAdmin,
      managers,
      (t) => t.memberLeft({ name, album: channel.name }),
      { type: "member_left", ...data, person_name: name ?? "" },
    );
  } else {
    const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
    await pushNotificationToUsers(
      supabaseAdmin,
      [userId],
      (t) => t.memberRemoved({ actor, album: channel.name }),
      { type: "member_removed" },
    );
  }
}

/** A Co-Admin is gone (migrations/0057): stepped down -> the Admin hears
 * it; removed by the Admin -> that person does. A handover makes the
 * Co-Admin the new Admin, which also deletes their Co-Admin row -- that is
 * not a removal, "Du bist jetzt Admin" already tells them. */
async function coAdminRemoved(supabaseAdmin: Admin, spaceId: string, userId: string, actorId: string | null) {
  const { data: space } = await supabaseAdmin.from("spaces").select("name, owner_id").eq("id", spaceId).maybeSingle();
  if (!space || space.owner_id === userId) return;
  const data = { space_id: spaceId, space_name: space.name as string };
  if (actorId === userId) {
    const name = await displayName(supabaseAdmin, userId);
    await pushNotificationToUsers(
      supabaseAdmin,
      [space.owner_id as string],
      (t) => t.coAdminSteppedDown({ name, space: space.name }),
      { type: "co_admin_stepped_down", ...data, person_name: name ?? "" },
    );
  } else {
    const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
    await pushNotificationToUsers(
      supabaseAdmin,
      [userId],
      (t) => t.coAdminRemoved({ actor, space: space.name }),
      { type: "co_admin_removed" },
    );
  }
}

// --- migrations/0064: the remaining silent changes ---------------------------

/** A Frame was renamed, paired, revoked/reactivated or had a setting
 * changed -> the Space's Admin and Co-Admins, except whoever did it. */
// deno-lint-ignore no-explicit-any
async function frameChanged(supabaseAdmin: Admin, p: Record<string, any>) {
  const { data: frame } = await supabaseAdmin.from("frames").select("space_id, spaces(name)").eq("id", p.frame_id).maybeSingle();
  if (!frame) return;
  // deno-lint-ignore no-explicit-any
  const spaceName = (frame.spaces as any)?.name ?? "";
  const actorId = (p.actor_id ?? null) as string | null;
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const recipients = (await spaceManagerIds(supabaseAdmin, frame.space_id as string)).filter((u) => u !== actorId);
  const data = { type: "frame_changed", space_id: frame.space_id as string, space_name: spaceName, frame_name: p.new_name as string };

  const frameName = p.new_name as string;
  const messages: ((t: PushTexts) => { title: string; body: string })[] = [];
  if (p.old_state === "pending" && p.new_state === "active") {
    messages.push((t) => t.framePaired({ frame: frameName, space: spaceName }));
  } else if (p.old_state !== p.new_state && p.new_state === "revoked") {
    messages.push((t) => t.frameRevoked({ actor, frame: frameName, space: spaceName }));
  } else if (p.old_state === "revoked" && p.new_state === "active") {
    messages.push((t) => t.frameReactivated({ actor, frame: frameName, space: spaceName }));
  }
  if (p.old_name !== p.new_name) {
    messages.push((t) => t.frameRenamed({ actor, oldName: p.old_name as string, newName: frameName }));
  }
  if (p.video_sound !== null && p.video_sound !== undefined) {
    messages.push((t) => t.frameVideoSound({ actor, frame: frameName, on: p.video_sound === true }));
  }
  if (p.channel_switch !== null && p.channel_switch !== undefined) {
    messages.push((t) => t.frameAlbumSwitch({ actor, frame: frameName, on: p.channel_switch === true }));
  }
  if (p.current_channel_id) {
    // "Jetzt zeigen" in the app (migrations/0069).
    const { data: channel } = await supabaseAdmin.from("channels").select("name").eq("id", p.current_channel_id).maybeSingle();
    if (channel) {
      messages.push((t) => t.frameShowsNow({ actor, frame: frameName, album: channel.name as string }));
    }
  }
  for (const m of messages) await pushNotificationToUsers(supabaseAdmin, recipients, m, data);
}

async function frameAlbumRemoved(supabaseAdmin: Admin, frameId: string, channelId: string, actorId: string | null) {
  const [{ data: frame }, { data: channel }] = await Promise.all([
    supabaseAdmin.from("frames").select("name, space_id, spaces(name)").eq("id", frameId).maybeSingle(),
    supabaseAdmin.from("channels").select("name").eq("id", channelId).maybeSingle(),
  ]);
  if (!frame || !channel) return;
  // deno-lint-ignore no-explicit-any
  const spaceName = (frame.spaces as any)?.name ?? "";
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const recipients = (await spaceManagerIds(supabaseAdmin, frame.space_id as string)).filter((u) => u !== actorId);
  await pushNotificationToUsers(
    supabaseAdmin,
    recipients,
    (t) => t.frameAlbumRemoved({ actor, frame: frame.name, album: channel.name }),
    { type: "frame_changed", space_id: frame.space_id as string, space_name: spaceName, frame_name: frame.name as string },
  );
}

async function albumCreated(supabaseAdmin: Admin, channelId: string, actorId: string | null) {
  const { data: channel } = await supabaseAdmin.from("channels").select("name, space_id").eq("id", channelId).maybeSingle();
  if (!channel) return;
  const { data: space } = await supabaseAdmin.from("spaces").select("name").eq("id", channel.space_id).maybeSingle();
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const managers = await spaceManagerIds(supabaseAdmin, channel.space_id as string);
  const recipients = managers.filter((u) => u !== actorId);
  // Made by someone with the right to create albums (migrations/0109), not
  // a manager: nothing goes onto a Frame by itself -- the managers are asked.
  const byManager = !actorId || managers.includes(actorId);
  let frames: { name: string }[] = [];
  if (!byManager) {
    const { data } = await supabaseAdmin.from("frames").select("name").eq("space_id", channel.space_id).eq("lifecycle_state", "active");
    frames = (data ?? []) as { name: string }[];
  }
  const ask = frames.length > 0;
  await pushNotificationToUsers(
    supabaseAdmin,
    recipients,
    (t) =>
      ask
        ? t.albumCreatedAsk({ actor, album: channel.name, frame: frames.length === 1 ? frames[0].name : null })
        : t.albumCreated({ actor, album: channel.name, space: space?.name ?? "" }),
    { type: "album_created", channel_id: channelId, channel_name: channel.name as string, ...(ask ? { offer_frames: "1" } : {}) },
  );
}

/** A proposal decided by a manager (migrations/0111): the proposer hears
 * it; approved, the person gets the usual album invitation. */
// deno-lint-ignore no-explicit-any
async function proposalDecided(supabaseAdmin: Admin, p: Record<string, any>) {
  const { data: channel } = await supabaseAdmin.from("channels").select("name").eq("id", p.channel_id).maybeSingle();
  if (!channel) return;
  const person = await displayName(supabaseAdmin, p.invitee_id as string);
  if (p.proposer_id) {
    await pushNotificationToUsers(
      supabaseAdmin,
      [p.proposer_id as string],
      (t) => t.proposalDecided({ person, album: channel.name as string, approved: p.approved === true }),
      { type: "proposal_decided", channel_id: p.channel_id as string, channel_name: channel.name as string },
    );
  }
  if (p.approved === true) {
    await pushNotificationToUsers(
      supabaseAdmin,
      [p.invitee_id as string],
      (t) => t.memberInvite({ album: channel.name as string }),
      { type: "channel_membership_invite", channel_id: p.channel_id as string, channel_name: channel.name as string },
    );
  }
}

/** An invitation to "Darf Alben anlegen" answered (migrations/0110): the inviter hears it. */
// deno-lint-ignore no-explicit-any
async function albumCreatorDecided(supabaseAdmin: Admin, p: Record<string, any>) {
  const { data: space } = await supabaseAdmin.from("spaces").select("name").eq("id", p.space_id).maybeSingle();
  if (!space) return;
  // A QR code has no inviter of its own: then the Space's managers.
  const recipients = p.inviter_id ? [p.inviter_id as string] : await spaceManagerIds(supabaseAdmin, p.space_id as string);
  const person = await displayName(supabaseAdmin, p.user_id as string);
  await pushNotificationToUsers(
    supabaseAdmin,
    recipients.filter((u) => u !== p.user_id),
    (t) => t.albumCreatorDecided({ person, space: space.name as string, accepted: p.accepted === true }),
    { type: "album_creator_decided", space_id: p.space_id as string, space_name: space.name as string },
  );
}

/** "Darf Alben anlegen" taken away (migrations/0109/0110): the person hears it. */
// deno-lint-ignore no-explicit-any
async function albumRightChanged(supabaseAdmin: Admin, p: Record<string, any>) {
  const { data: space } = await supabaseAdmin.from("spaces").select("name").eq("id", p.space_id).maybeSingle();
  if (!space) return;
  const actor = p.actor_id ? await displayName(supabaseAdmin, p.actor_id) : null;
  await pushNotificationToUsers(
    supabaseAdmin,
    [p.user_id as string],
    (t) => t.albumRight({ actor, space: space.name as string, granted: p.granted === true }),
    { type: "album_right_changed", space_id: p.space_id as string, space_name: space.name as string },
  );
}

// deno-lint-ignore no-explicit-any
async function albumRenamed(supabaseAdmin: Admin, p: Record<string, any>) {
  const actorId = (p.actor_id ?? null) as string | null;
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const recipients = (await channelAudience(supabaseAdmin, p.channel_id)).filter((u) => u !== actorId);
  await pushNotificationToUsers(
    supabaseAdmin,
    recipients,
    (t) => t.albumRenamed({ actor, oldName: p.old_name, newName: p.new_name }),
    { type: "album_renamed", channel_id: p.channel_id, channel_name: p.new_name },
  );
}

/** Everyone who sees the Space or any of its albums hears about it. */
// deno-lint-ignore no-explicit-any
async function spaceRenamed(supabaseAdmin: Admin, p: Record<string, any>) {
  const actorId = (p.actor_id ?? null) as string | null;
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const people = new Set(await spaceManagerIds(supabaseAdmin, p.space_id));
  const { data: channels } = await supabaseAdmin.from("channels").select("id").eq("space_id", p.space_id).is("deleted_at", null);
  for (const c of channels ?? []) for (const u of await channelAudience(supabaseAdmin, c.id as string)) people.add(u);
  if (actorId) people.delete(actorId);
  await pushNotificationToUsers(
    supabaseAdmin,
    [...people],
    (t) => t.spaceRenamed({ actor, oldName: p.old_name, newName: p.new_name }),
    { type: "space_renamed", space_id: p.space_id, space_name: p.new_name },
  );
}

/** A Space's, album's or Frame's own picture changed (migrations/0066) ->
 * the same people a rename reaches, except whoever did it. */
// deno-lint-ignore no-explicit-any
async function pictureChanged(supabaseAdmin: Admin, p: Record<string, any>) {
  const actorId = (p.actor_id ?? null) as string | null;
  const actor = actorId ? await displayName(supabaseAdmin, actorId) : null;
  const removed = p.removed === true;
  if (p.kind === "space") {
    const { data: space } = await supabaseAdmin.from("spaces").select("name").eq("id", p.id).maybeSingle();
    if (!space) return;
    const people = new Set(await spaceManagerIds(supabaseAdmin, p.id));
    const { data: channels } = await supabaseAdmin.from("channels").select("id").eq("space_id", p.id).is("deleted_at", null);
    for (const c of channels ?? []) for (const u of await channelAudience(supabaseAdmin, c.id as string)) people.add(u);
    if (actorId) people.delete(actorId);
    await pushNotificationToUsers(
      supabaseAdmin,
      [...people],
      (t) => t.spacePicture({ actor, space: space.name, removed }),
      { type: "space_renamed", space_id: p.id, space_name: space.name as string },
    );
  } else if (p.kind === "album") {
    const { data: channel } = await supabaseAdmin.from("channels").select("name").eq("id", p.id).maybeSingle();
    if (!channel) return;
    const people = (await channelAudience(supabaseAdmin, p.id)).filter((u) => u !== actorId);
    await pushNotificationToUsers(
      supabaseAdmin,
      people,
      (t) => removed ? t.albumCoverAutomatic({ actor, album: channel.name }) : t.albumCoverNew({ actor, album: channel.name }),
      { type: "album_renamed", channel_id: p.id, channel_name: channel.name as string },
    );
  } else if (p.kind === "frame") {
    const { data: frame } = await supabaseAdmin.from("frames").select("name, space_id, spaces(name)").eq("id", p.id).maybeSingle();
    if (!frame) return;
    // deno-lint-ignore no-explicit-any
    const spaceName = (frame.spaces as any)?.name ?? "";
    const people = (await spaceManagerIds(supabaseAdmin, frame.space_id as string)).filter((u) => u !== actorId);
    await pushNotificationToUsers(
      supabaseAdmin,
      people,
      (t) => t.framePicture({ actor, frame: frame.name, removed }),
      { type: "frame_changed", space_id: frame.space_id as string, space_name: spaceName, frame_name: frame.name as string },
    );
  }
}
