// Group invite links and withdrawing links (migrations/0121, 2026-12-11,
// "Link für mehrere"): a group link lets many ask (each request remembers
// the link), a manager confirms; "invite-links" lists open links with
// waiting/joined counts and withdraws them -- withdrawing stops new
// people only (members stay, open requests stay answerable).
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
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

Deno.test("group invite links: many ask, manager confirms, withdraw stops new ones", async () => {
  const admin = await createThrowawayUser("gladm");
  const a = await createThrowawayUser("glaaa");
  const b = await createThrowawayUser("glbbb");
  const c = await createThrowawayUser("glccc");
  const d = await createThrowawayUser("glddd");
  const spaces: string[] = [];
  try {
    for (const [u, n] of [[admin, "GL Admin"], [a, "GL A"], [b, "GL B"], [c, "GL C"], [d, "GL D"]] as const) {
      await ensureProfile(u.id, n);
    }
    const tok = async (u: { email: string }) => (await accessTokenFor(u.email)).accessToken;
    const [adminT, aT, bT, cT, dT] = await Promise.all([admin, a, b, c, d].map(tok));
    const space = await createSpace(adminT, "GL Space");
    spaces.push(space);
    const album = await createChannel(adminT, space, "GL Album");

    const group = await invoke("create-invite-code", adminT, { kind: "album_member", target_id: album, personal: true, group: true });
    assertEquals(group.status, 200, JSON.stringify(group.body));
    assertEquals(group.body.group, true);
    const personal = await invoke("create-invite-code", adminT, { kind: "album_member", target_id: album, personal: true });

    // Two people through the group link: both ask (even "via qr").
    assertEquals((await invoke("redeem-invite-code", aT, { code: group.body.code, via: "typed" })).body.status, "requested");
    assertEquals((await invoke("redeem-invite-code", bT, { code: group.body.code, via: "qr" })).body.status, "requested");
    const { body: reqs } = await svc(`channel_membership_requests?channel_id=eq.${album}&select=user_id,status,invite_code_id`);
    assertEquals((reqs as { invite_code_id: string }[]).length, 2);

    // Only managers list; the list shows both links, 2 waiting.
    assertEquals((await invoke("invite-links", aT, { action: "list", channel_id: album })).status, 403);
    let list = await invoke("invite-links", adminT, { action: "list", channel_id: album });
    assertEquals(list.status, 200, JSON.stringify(list.body));
    let links = list.body.links as { id: string; group: boolean; waiting: number; joined: number; mine: boolean }[];
    assertEquals(links.length, 2);
    const g = links.find((l) => l.group)!;
    assertEquals([g.waiting, g.joined, g.mine], [2, 0, true]);

    // Confirm A (as the manager would in Neuigkeiten).
    const { body: reqA } = await svc(`channel_membership_requests?channel_id=eq.${album}&user_id=eq.${a.id}&select=id`);
    await svc(`channel_membership_requests?id=eq.${(reqA as { id: string }[])[0].id}`, {
      method: "PATCH",
      // Only the status, as the app sends it: decided_at is set by the
      // server (migrations/0123).
      body: JSON.stringify({ status: "accepted" }),
    });
    const { body: decidedA } = await svc(`channel_membership_requests?id=eq.${(reqA as { id: string }[])[0].id}&select=decided_at`);
    assertEquals((decidedA as { decided_at: string | null }[])[0].decided_at !== null, true);
    list = await invoke("invite-links", adminT, { action: "list", channel_id: album });
    links = list.body.links;
    assertEquals([links.find((l) => l.group)!.waiting, links.find((l) => l.group)!.joined], [1, 1]);

    // Withdraw the group link: C can't come any more, A stays, B still waits.
    assertEquals((await invoke("invite-links", aT, { action: "revoke", code_id: g.id })).status, 403);
    assertEquals((await invoke("invite-links", adminT, { action: "revoke", code_id: g.id })).body.status, "revoked");
    const refused = await invoke("redeem-invite-code", cT, { code: group.body.code, via: "typed" });
    assertEquals([refused.status, refused.body.error], [410, "revoked_code"]);
    // The web page says "zurückgezogen", not just "gilt nicht mehr".
    assertEquals((await invoke("invite-preview", cT, { code: group.body.code })).body.status, "revoked");
    const { body: memA } = await svc(`channel_members?channel_id=eq.${album}&user_id=eq.${a.id}&select=user_id`);
    assertEquals((memA as unknown[]).length, 1);
    const { body: reqB } = await svc(`channel_membership_requests?channel_id=eq.${album}&user_id=eq.${b.id}&select=status`);
    assertEquals(reqB, [{ status: "pending" }]);

    // Withdraw the personal link before use: D gets revoked_code; list is empty.
    const p = (await invoke("invite-links", adminT, { action: "list", channel_id: album })).body.links as { id: string }[];
    assertEquals(p.length, 1);
    await invoke("invite-links", adminT, { action: "revoke", code_id: p[0].id });
    assertEquals((await invoke("redeem-invite-code", dT, { code: personal.body.code, via: "typed" })).body.error, "revoked_code");
    assertEquals((await invoke("invite-links", adminT, { action: "list", channel_id: album })).body.links, []);

    // An ordinary (QR) code that was renewed still answers invalid_code, as before.
    const qr = (await invoke("create-invite-code", adminT, { kind: "album_member", target_id: album })).body.code;
    await invoke("create-invite-code", adminT, { kind: "album_member", target_id: album, renew: true });
    assertEquals((await invoke("redeem-invite-code", dT, { code: qr, via: "qr" })).body.error, "invalid_code");
  } finally {
    for (const s of spaces) await deleteSpace(s);
    for (const u of [admin, a, b, c, d]) await deleteUser(u.id);
  }
});
