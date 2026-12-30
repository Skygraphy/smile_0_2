// Verwaltung on smileapp.app (2026-12-08): overviews for the Super-Admin only,
// read-only for now.
//
//   users   everyone with a Smile account: name, e-mail, Smile name, since
//           when, last sign-in, and how much they use (Spaces they manage,
//           albums they are in, photos/videos sent, Frames in their Spaces).
//   frames  every Frame (2026-12-30): Space, Space-Admin, device, version,
//           battery, last seen, state, control level, number of albums.
//   plans   every Space with its Frames and its plan rows (trial, Google
//           Play, voucher, staff): what covers it now and until when.
//
// No photos, no album names: the Verwaltung sees accounts and plans, never
// what people share.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders, jsonResponse } from "../_shared/cors.ts";
import { adminAccess } from "../_shared/admin-access.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

/** All rows of a table, page by page (PostgREST returns at most 1000). */
// deno-lint-ignore no-explicit-any
async function all(admin: any, table: string, columns: string): Promise<Row[]> {
  const out: Row[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await admin.from(table).select(columns).range(from, from + 999);
    if (error) throw error;
    out.push(...(data ?? []));
    if (!data || data.length < 1000) return out;
  }
}

/** Every auth user (id, e-mail, created, last sign-in). */
// deno-lint-ignore no-explicit-any
async function authUsers(admin: any): Promise<Row[]> {
  const out: Row[] = [];
  for (let page = 1; ; page++) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) throw error;
    out.push(...data.users);
    if (data.users.length < 1000) return out;
  }
}

function count(rows: Row[], key: string): Map<string, number> {
  const m = new Map<string, number>();
  for (const r of rows) m.set(r[key], (m.get(r[key]) ?? 0) + 1);
  return m;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ error: "method_not_allowed" }, 405);

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader) return jsonResponse({ error: "missing_authorization" }, 401);
  const asUser = createClient(supabaseUrl, serviceRoleKey, { global: { headers: { Authorization: authHeader } } });
  const { data: userData, error: userError } = await asUser.auth.getUser();
  if (userError || !userData.user) return jsonResponse({ error: "invalid_session" }, 401);

  let body: { action?: string };
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400);
  }
  const admin = createClient(supabaseUrl, serviceRoleKey);
  const access = await adminAccess(admin, userData.user.id);
  // Super-Admin only (Ernst 2026-12-08: Abos and Benutzer for now only him).
  if (!access) return jsonResponse({ error: "not_admin" }, 403);
  if (access.role !== "super_admin") return jsonResponse({ error: "forbidden" }, 403);

  try {
    if (body.action === "users") {
      const [users, profiles, spaces, coOwners, members, media, frames, admins, tokens, activeFrames, config] = await Promise.all([
        authUsers(admin),
        all(admin, "profiles", "user_id, display_name, handle, language"),
        all(admin, "spaces", "id, owner_id"),
        all(admin, "space_co_owners", "space_id, user_id"),
        all(admin, "channel_members", "user_id"),
        all(admin, "media_items", "sender_id"),
        all(admin, "frames", "space_id"),
        all(admin, "admin_users", "user_id, role"),
        // Which Smile each phone and Frame runs (migrations/0118/0119, 2026-12-10).
        all(admin, "user_push_tokens", "user_id, app_version, updated_at"),
        all(admin, "frames", "current_app_version, lifecycle_state"),
        admin.from("app_config").select("min_app_version").maybeSingle().then((r) => r.data),
      ]);
      // Phones seen in the last 60 days count; an old token of a reinstalled app would not.
      const recent = tokens.filter((t) => Date.now() - Date.parse(t.updated_at) < 60 * 86400 * 1000);
      const appsOf = new Map<string, (string | null)[]>();
      for (const t of recent) (appsOf.get(t.user_id) ?? appsOf.set(t.user_id, []).get(t.user_id)!).push(t.app_version ?? null);
      const tally = (vs: (string | null)[]) => {
        const m: Record<string, number> = {};
        for (const v of vs) m[v ?? ""] = (m[v ?? ""] ?? 0) + 1;
        return m;
      };
      const versions = {
        min: (config?.min_app_version as string | null) ?? null,
        phones: tally(recent.map((t) => t.app_version ?? null)),
        frames: tally(activeFrames.filter((x) => x.lifecycle_state === "active").map((x) => x.current_app_version ?? null)),
      };
      const prof = new Map(profiles.map((p) => [p.user_id, p]));
      const framesPerSpace = count(frames, "space_id");
      const managed = new Map<string, Set<string>>();
      const add = (u: string, s: string) => (managed.get(u) ?? managed.set(u, new Set()).get(u)!).add(s);
      for (const s of spaces) add(s.owner_id, s.id);
      for (const c of coOwners) add(c.user_id, c.space_id);
      const albums = count(members, "user_id");
      const sent = count(media, "sender_id");
      const role = new Map(admins.map((a) => [a.user_id, a.role]));
      const list = users.map((u) => {
        const p = prof.get(u.id);
        const own = managed.get(u.id) ?? new Set<string>();
        let fr = 0;
        for (const s of own) fr += framesPerSpace.get(s) ?? 0;
        return {
          id: u.id,
          email: u.email ?? null,
          name: p?.display_name ?? null,
          handle: p?.handle ?? null,
          language: p?.language ?? null,
          created_at: u.created_at,
          last_sign_in_at: u.last_sign_in_at ?? null,
          spaces: own.size,
          albums: albums.get(u.id) ?? 0,
          sent: sent.get(u.id) ?? 0,
          frames: fr,
          admin_role: role.get(u.id) ?? null,
          apps: appsOf.get(u.id) ?? [],
        };
      });
      list.sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
      return jsonResponse({ users: list, versions });
    }

    if (body.action === "frames") {
      const [frames, spaces, links, profiles, config] = await Promise.all([
        all(admin, "frames", "id, name, space_id, lifecycle_state, device_model, current_app_version, battery_level, is_charging, last_seen_at, created_at, paired_at, control_level"),
        all(admin, "spaces", "id, name, owner_id, deleted_at"),
        all(admin, "frame_channels", "frame_id"),
        all(admin, "profiles", "user_id, display_name"),
        admin.from("app_config").select("min_app_version").maybeSingle().then((r) => r.data),
      ]);
      const space = new Map(spaces.map((x) => [x.id, x]));
      const name = new Map(profiles.map((x) => [x.user_id, x.display_name]));
      const albums = count(links, "frame_id");
      const list = frames.map((f) => {
        const s = space.get(f.space_id);
        return {
          id: f.id,
          name: f.name,
          space: s?.name ?? null,
          space_deleted: !!s?.deleted_at,
          admin: s ? name.get(s.owner_id) ?? null : null,
          state: f.lifecycle_state,
          device: f.device_model ?? null,
          version: f.current_app_version ?? null,
          battery: f.battery_level ?? null,
          charging: f.is_charging ?? null,
          last_seen_at: f.last_seen_at ?? null,
          since: f.paired_at ?? f.created_at,
          level: f.control_level ?? null,
          albums: albums.get(f.id) ?? 0,
        };
      });
      return jsonResponse({ frames: list, min: (config?.min_app_version as string | null) ?? null });
    }

    if (body.action === "plans") {
      const [spaces, plans, frames, profiles, users] = await Promise.all([
        all(admin, "spaces", "id, name, owner_id, created_at"),
        all(admin, "space_plans", "id, space_id, source, frames, starts_at, ends_at, payer_id, store_product, will_renew, billing_issue, created_at"),
        all(admin, "frames", "space_id, lifecycle_state, last_seen_at"),
        all(admin, "profiles", "user_id, display_name"),
        authUsers(admin),
      ]);
      const name = new Map(profiles.map((p) => [p.user_id, p.display_name]));
      const mail = new Map(users.map((u) => [u.id, u.email]));
      const now = Date.now();
      const list = spaces.map((s) => {
        const rows = plans
          .filter((p) => p.space_id === s.id)
          .sort((a, b) => String(b.starts_at).localeCompare(String(a.starts_at)))
          .map((p) => ({
            source: p.source,
            frames: p.frames,
            starts_at: p.starts_at,
            ends_at: p.ends_at,
            will_renew: p.will_renew,
            billing_issue: p.billing_issue,
            store_product: p.store_product,
            payer: p.payer_id ? { name: name.get(p.payer_id) ?? null, email: mail.get(p.payer_id) ?? null } : null,
            active: Date.parse(p.starts_at) <= now && (!p.ends_at || Date.parse(p.ends_at) > now),
          }));
        const active = rows.filter((r) => r.active);
        const current = active.sort((a, b) => b.frames - a.frames)[0] ?? null;
        const fs = frames.filter((f) => f.space_id === s.id);
        return {
          id: s.id,
          name: s.name,
          created_at: s.created_at,
          owner: { name: name.get(s.owner_id) ?? null, email: mail.get(s.owner_id) ?? null },
          frames_total: fs.length,
          frames_active: fs.filter((f) => f.lifecycle_state === "active").length,
          frames_online: fs.filter((f) => f.last_seen_at && now - Date.parse(f.last_seen_at) < 15 * 60 * 1000).length,
          current,
          plans: rows,
        };
      });
      list.sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
      return jsonResponse({ spaces: list });
    }
  } catch (e) {
    console.error("admin-overview", e);
    return jsonResponse({ error: "server_error" }, 500);
  }
  return jsonResponse({ error: "unknown_action" }, 400);
});
