// "Admin nicht erreichbar" (migrations/0122, 2026-12-11): a Space admin who
// hasn't opened Smile for 60 days -> without a Co-Admin everyone in the
// Space's albums hears once (not again on the next run), and again when the
// admin is back. last_seen_at follows the phone's push token (trigger).
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  requireEnv,
  svc,
  invoke,
  createThrowawayUser,
  deleteUser,
  deleteSpace,
  accessTokenFor,
  ensureProfile,
  createSpace,
  createChannel,
} from "./helpers.ts";

async function runHealthCheck(): Promise<void> {
  const before = (await svc(`internal_calls?fn=eq.health-check&select=id&order=id.desc&limit=1`)).body as { id: number }[];
  const lastId = before[0]?.id ?? 0;
  const run = await svc("rpc/invoke_internal", { method: "POST", body: JSON.stringify({ fn: "health-check", body: {} }) });
  assertEquals(run.status, 204, JSON.stringify(run.body));
  for (let i = 0; i < 30; i++) {
    await new Promise((r) => setTimeout(r, 1000));
    const { body } = await svc(`internal_calls?fn=eq.health-check&id=gt.${lastId}&select=sent_at`);
    if ((body as { sent_at: string | null }[]).some((c) => c.sent_at)) break;
  }
  await new Promise((r) => setTimeout(r, 8000));
}

async function titles(userId: string): Promise<string[]> {
  const { body } = await svc(`user_notifications?user_id=eq.${userId}&select=title&order=created_at.desc`);
  return (body as { title: string }[]).map((r) => r.title);
}

Deno.test("an admin away for 60 days is reported to the Space once, and again when back", async () => {
  requireEnv();
  const admin = await createThrowawayUser("awadm");
  const member = await createThrowawayUser("awmem");
  let space: string | undefined;
  try {
    await ensureProfile(admin.id, "AW Admin");
    await ensureProfile(member.id, "AW Member");
    const { accessToken: adminT } = await accessTokenFor(admin.email);
    const { accessToken: memberT } = await accessTokenFor(member.email);
    space = await createSpace(adminT, "AW Space");
    const album = await createChannel(adminT, space, "AW Album");
    const code = (await invoke("create-invite-code", adminT, { kind: "album_member", target_id: album })).body.code;
    assertEquals((await invoke("redeem-invite-code", memberT, { code, via: "qr" })).body.status, "joined");

    // The trigger: a token upsert moves last_seen_at.
    const seen = new Date(Date.now() - 61 * 24 * 3600 * 1000).toISOString();
    const token = await svc("user_push_tokens", {
      method: "POST",
      headers: { Prefer: "return=minimal" },
      body: JSON.stringify({ user_id: admin.id, fcm_token: `aw-test-${admin.id}`, updated_at: seen }),
    });
    assertEquals(token.status < 300, true, JSON.stringify(token.body));
    const { body: prof } = await svc(`profiles?user_id=eq.${admin.id}&select=last_seen_at`);
    assertEquals(new Date((prof as { last_seen_at: string }[])[0].last_seen_at).getTime(), new Date(seen).getTime());

    await runHealthCheck();
    assertEquals((await titles(member.id)).filter((t) => t === "AW Admin ist nicht mehr erreichbar").length, 1);
    assertEquals((await titles(admin.id)).some((t) => t.includes("nicht mehr erreichbar")), false);

    await runHealthCheck();
    assertEquals((await titles(member.id)).filter((t) => t.startsWith("AW Admin ist nicht mehr erreichbar")).length, 1);

    await svc(`profiles?user_id=eq.${admin.id}`, { method: "PATCH", body: JSON.stringify({ last_seen_at: new Date().toISOString() }) });
    await runHealthCheck();
    assertEquals((await titles(member.id)).includes("AW Admin ist wieder da"), true);
  } finally {
    if (space) {
      await svc(`health_alerts?key=eq.admin_away:${space}`, { method: "DELETE" });
      await deleteSpace(space);
    }
    await svc(`user_push_tokens?user_id=eq.${admin.id}`, { method: "DELETE" });
    await deleteUser(admin.id);
    await deleteUser(member.id);
  }
});
