// Personal invite links (migrations/0120, 2026-12-11, "Einladen
// vereinfachen"): "Link schicken" makes a new code per person, valid 7
// days; whoever redeems it first is in the album at once (even typed, no
// admin approval); the same person may redeem it again, anyone else gets
// used_code; the public preview says "used". The QR/typed code of the
// album stays as it was.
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

const preview = async (code: string) => {
  const res = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/invite-preview?code=${code}`);
  return await res.json();
};

Deno.test("personal invite links: one person, in at once, 7 days", async () => {
  const admin = await createThrowawayUser("pladm");
  const lisa = await createThrowawayUser("pllis");
  const other = await createThrowawayUser("ploth");
  const spaces: string[] = [];
  try {
    await ensureProfile(admin.id, "PL Admin");
    await ensureProfile(lisa.id, "PL Lisa");
    await ensureProfile(other.id, "PL Other");
    const { accessToken: adminToken } = await accessTokenFor(admin.email);
    const { accessToken: lisaToken } = await accessTokenFor(lisa.email);
    const { accessToken: otherToken } = await accessTokenFor(other.email);
    const space = await createSpace(adminToken, "PL Space");
    spaces.push(space);
    const album = await createChannel(adminToken, space, "PL Album");

    // The album's ordinary code first: personal links never replace it.
    const shared = (await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album })).body.code;

    // Each "Link schicken" is a new code, valid about 7 days.
    const a = await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album, personal: true });
    assertEquals(a.status, 200, JSON.stringify(a.body));
    assertEquals(a.body.personal, true);
    const days = (new Date(a.body.expires_at).getTime() - Date.now()) / 86400000;
    assertEquals(days > 6.9 && days < 7.1, true, `${days}`);
    const b = await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album, personal: true });
    assertEquals(a.body.code === b.body.code, false);
    assertEquals(a.body.code === shared || b.body.code === shared, false);
    assertEquals((await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album })).body.code, shared);
    assertEquals((await invoke("create-invite-code", otherToken, { kind: "album_member", target_id: album, personal: true })).status, 403);

    assertEquals((await preview(a.body.code)).status, "ok");

    // Lisa, from the message (typed/link): in at once.
    const joined = await invoke("redeem-invite-code", lisaToken, { code: a.body.code, via: "typed" });
    assertEquals(joined.body.status, "joined", JSON.stringify(joined.body));
    const { body: members } = await svc(`channel_members?channel_id=eq.${album}&user_id=eq.${lisa.id}&select=user_id`);
    assertEquals((members as unknown[]).length, 1);

    // Used now: the preview says so, someone else can't, Lisa again can.
    assertEquals((await preview(a.body.code)).status, "used");
    const refused = await invoke("redeem-invite-code", otherToken, { code: a.body.code, via: "typed" });
    assertEquals(refused.status, 410);
    assertEquals(refused.body.error, "used_code");
    assertEquals((await invoke("redeem-invite-code", lisaToken, { code: a.body.code, via: "typed" })).body.status, "already_member");

    // The other link still works for one other person.
    assertEquals((await invoke("redeem-invite-code", otherToken, { code: b.body.code, via: "typed" })).body.status, "joined");

    // Renewing the ordinary code leaves personal links alone.
    await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album, renew: true });
    const { body: rows } = await svc(`invite_codes?code=in.(${a.body.code},${b.body.code})&select=revoked_at`);
    assertEquals((rows as { revoked_at: string | null }[]).every((r) => r.revoked_at === null), true);

    // The ordinary code typed in still only asks (as before).
    const fresh = (await invoke("create-invite-code", adminToken, { kind: "album_member", target_id: album })).body.code;
    const third = await createThrowawayUser("plthr");
    try {
      await ensureProfile(third.id, "PL Third");
      const { accessToken: thirdToken } = await accessTokenFor(third.email);
      assertEquals((await invoke("redeem-invite-code", thirdToken, { code: fresh, via: "typed" })).body.status, "requested");
    } finally {
      await deleteUser(third.id);
    }
  } finally {
    for (const s of spaces) await deleteSpace(s);
    await deleteUser(admin.id);
    await deleteUser(lisa.id);
    await deleteUser(other.id);
  }
});
