// Verwaltung "Abos" and "Benutzer" (2026-12-08): only the Super-Admin sees
// them; the lists carry accounts and plans, never photos or album names.
import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { requireEnv, svc, invoke, createThrowawayUser, deleteUser, deleteSpace, accessTokenFor, ensureProfile, createSpace } from "./helpers.ts";

Deno.test("admin_overview: users and plans for the Super-Admin only", async () => {
  requireEnv();
  const boss = await createThrowawayUser("ovsuper");
  const helper = await createThrowawayUser("ovhelper");
  const owner = await createThrowawayUser("ovowner");
  let spaceId: string | null = null;
  try {
    await ensureProfile(boss.id, "Chef Übersicht");
    await ensureProfile(owner.id, "Olga Owner");
    const ins = await svc("admin_users", { method: "POST", body: JSON.stringify({ user_id: boss.id, role: "super_admin" }) });
    assert(ins.status < 300, `a Super-Admin already exists in this project? ${JSON.stringify(ins.body)}`);
    await svc("admin_users", { method: "POST", body: JSON.stringify({ user_id: helper.id, role: "admin", can_feedback: true, can_vouchers: true }) });

    const b = await accessTokenFor(boss.email);
    const h = await accessTokenFor(helper.email);
    const o = await accessTokenFor(owner.email);
    spaceId = await createSpace(o.accessToken, "Übersicht-Space");
    const in30 = new Date(Date.now() + 30 * 864e5).toISOString();
    await svc("space_plans", { method: "POST", body: JSON.stringify({ space_id: spaceId, source: "voucher", frames: 3, ends_at: in30 }) });

    // Only the Super-Admin: an Admin with every tick and a normal user are refused.
    assertEquals((await invoke("admin-overview", h.accessToken, { action: "users" })).status, 403);
    assertEquals((await invoke("admin-overview", o.accessToken, { action: "plans" })).status, 403);
    assertEquals((await invoke("admin-overview", b.accessToken, { action: "nope" })).status, 400);

    const users = await invoke("admin-overview", b.accessToken, { action: "users" });
    assertEquals(users.status, 200, JSON.stringify(users.body));
    // deno-lint-ignore no-explicit-any
    const ou = (users.body.users as any[]).find((u) => u.id === owner.id);
    assertEquals([ou.name, ou.email, ou.spaces, ou.admin_role], ["Olga Owner", owner.email, 1, null]);
    // deno-lint-ignore no-explicit-any
    assertEquals((users.body.users as any[]).find((u) => u.id === boss.id).admin_role, "super_admin");
    // App versions (migrations/0118/0119, 2026-12-10): a summary and, per person, their phones' versions.
    assert(users.body.versions && typeof users.body.versions.phones === "object" && typeof users.body.versions.frames === "object", JSON.stringify(users.body.versions));
    assert(Array.isArray(ou.apps), "apps per person");

    const plans = await invoke("admin-overview", b.accessToken, { action: "plans" });
    assertEquals(plans.status, 200, JSON.stringify(plans.body));
    // deno-lint-ignore no-explicit-any
    const s = (plans.body.spaces as any[]).find((x) => x.id === spaceId);
    assertEquals([s.name, s.owner.name, s.current.source, s.current.frames, s.plans.length], ["Übersicht-Space", "Olga Owner", "voucher", 3, 1]);
    assertEquals(Object.keys(s).sort(), ["created_at", "current", "frames_active", "frames_online", "frames_total", "id", "name", "owner", "plans"]);
  } finally {
    if (spaceId) await deleteSpace(spaceId);
    await svc(`admin_users?user_id=in.(${boss.id},${helper.id})`, { method: "DELETE" });
    await deleteUser(boss.id);
    await deleteUser(helper.id);
    await deleteUser(owner.id);
  }
});
