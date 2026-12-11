// The links an album's managers have sent and that still count
// (migrations/0120/0121, 2026-12-11, "Offene Links" in the album info):
//   { action: "list", channel_id }   -> { links: [...] }
//   { action: "revoke", code_id }    -> { status: "revoked" }
// A link counts while it is neither expired nor withdrawn and -- for a
// personal link -- nobody has used it yet. Withdrawing stops new people
// only: who is in stays, open requests can still be answered.
// Who may: the album's managers (Administrator, Co-Admins), like
// create-invite-code.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders, jsonResponse } from "../_shared/cors.ts";
import { resolveChannelAccess } from "../_shared/channel-access.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

interface RequestBody {
  action: "list" | "revoke";
  channel_id?: string;
  code_id?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ error: "method_not_allowed" }, 405);
  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader) return jsonResponse({ error: "missing_authorization" }, 401);
  const asUser = createClient(supabaseUrl, serviceRoleKey, { global: { headers: { Authorization: authHeader } } });
  const { data: userData, error: userError } = await asUser.auth.getUser();
  if (userError || !userData.user) return jsonResponse({ error: "invalid_session" }, 401);
  const userId = userData.user.id;

  let body: RequestBody;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400);
  }
  const admin = createClient(supabaseUrl, serviceRoleKey);

  if (body.action === "revoke") {
    if (!body.code_id) return jsonResponse({ error: "code_id_required" }, 400);
    const { data: code } = await admin
      .from("invite_codes")
      .select("id, kind, target_id, revoked_at, single_use, group_link")
      .eq("id", body.code_id)
      .maybeSingle();
    if (!code || code.kind !== "album_member" || !(code.single_use || code.group_link)) {
      return jsonResponse({ error: "not_found" }, 404);
    }
    const access = await resolveChannelAccess(admin, code.target_id, userId);
    if (!access.isSco && !access.isStaff) return jsonResponse({ error: "not_channel_sco" }, 403);
    if (!code.revoked_at) {
      const { error } = await admin.from("invite_codes").update({ revoked_at: new Date().toISOString() }).eq("id", code.id);
      if (error) return jsonResponse({ error: "revoke_failed", detail: error.message }, 500);
    }
    return jsonResponse({ status: "revoked" });
  }

  if (body.action !== "list" || !body.channel_id) return jsonResponse({ error: "action_and_channel_required" }, 400);
  const access = await resolveChannelAccess(admin, body.channel_id, userId);
  if (!access.isSco && !access.isStaff) return jsonResponse({ error: "not_channel_sco" }, 403);

  const { data: rows, error } = await admin
    .from("invite_codes")
    .select("id, code, created_by, created_at, expires_at, single_use, group_link, used_by")
    .eq("kind", "album_member")
    .eq("target_id", body.channel_id)
    .is("revoked_at", null)
    .gt("expires_at", new Date().toISOString())
    .or("single_use.eq.true,group_link.eq.true")
    .order("created_at", { ascending: false });
  if (error) return jsonResponse({ error: "list_failed", detail: error.message }, 500);
  const open = (rows ?? []).filter((r) => r.group_link || !r.used_by);

  // Per group link: who is waiting and who came in through it.
  const groupIds = open.filter((r) => r.group_link).map((r) => r.id);
  const counts = new Map<string, { waiting: number; joined: number }>();
  if (groupIds.length) {
    const { data: requests } = await admin
      .from("channel_membership_requests")
      .select("invite_code_id, status")
      .in("invite_code_id", groupIds);
    for (const r of requests ?? []) {
      const c = counts.get(r.invite_code_id) ?? { waiting: 0, joined: 0 };
      if (r.status === "pending") c.waiting++;
      if (r.status === "accepted") c.joined++;
      counts.set(r.invite_code_id, c);
    }
  }
  const creatorIds = [...new Set(open.map((r) => r.created_by))];
  const { data: profiles } = creatorIds.length
    ? await admin.from("profiles").select("user_id, display_name").in("user_id", creatorIds)
    : { data: [] };
  const names = new Map((profiles ?? []).map((p) => [p.user_id, p.display_name]));

  return jsonResponse({
    links: open.map((r) => ({
      id: r.id,
      code: r.code,
      group: r.group_link === true,
      created_at: r.created_at,
      expires_at: r.expires_at,
      mine: r.created_by === userId,
      created_by_name: names.get(r.created_by) ?? null,
      waiting: counts.get(r.id)?.waiting ?? 0,
      joined: counts.get(r.id)?.joined ?? 0,
    })),
  });
});
