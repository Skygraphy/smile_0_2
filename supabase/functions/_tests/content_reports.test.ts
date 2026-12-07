// "Foto melden" (migrations/0117, 2026-12-07): a member reports someone
// else's photo with a reason; never their own or one they cannot see. The
// Verwaltung sees it with where it was and a picture, and can delete it
// everywhere -- the sender then hears the Smile team removed it.
import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  requireEnv,
  req,
  asService,
  svc,
  invoke,
  createThrowawayUser,
  deleteUser,
  accessTokenFor,
  ensureProfile,
  createSpace,
  createChannel,
  deleteSpace,
} from "./helpers.ts";

// A 1x1 JPEG.
const TINY_JPEG =
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=";

Deno.test("content report: reported, listed, deleted by the Verwaltung", async () => {
  requireEnv();
  const sender = await createThrowawayUser("crsend");
  const member = await createThrowawayUser("crmem");
  const stranger = await createThrowawayUser("crstr");
  const ops = await createThrowawayUser("crops");
  let space: string | undefined;
  try {
    await ensureProfile(sender.id, "CR Sender");
    await ensureProfile(member.id, "CR Member");
    await ensureProfile(stranger.id, "CR Stranger");
    await ensureProfile(ops.id, "CR Ops");
    await svc("admin_users", { method: "POST", body: JSON.stringify({ user_id: ops.id, role: "admin", can_feedback: true, can_vouchers: false }) });
    const s = await accessTokenFor(sender.email);
    const m = await accessTokenFor(member.email);
    const x = await accessTokenFor(stranger.email);
    const o = await accessTokenFor(ops.email);

    space = await createSpace(s.accessToken, "CR Space");
    const album = await createChannel(s.accessToken, space, "CR Album");
    await svc("channel_members", { method: "POST", body: JSON.stringify({ channel_id: album, user_id: member.id }) });
    const path = `test/${crypto.randomUUID()}.jpg`;
    const { url } = requireEnv();
    const up = await req(`${url}/storage/v1/object/media-thumbnails/${path}`, asService({
      method: "POST",
      headers: { "Content-Type": "image/jpeg" },
      body: Uint8Array.from(atob(TINY_JPEG), (c) => c.charCodeAt(0)),
    }));
    assert(up.status < 300, JSON.stringify(up.body));
    const { body: media } = await svc("media_items", {
      method: "POST",
      headers: { Prefer: "return=representation" },
      body: JSON.stringify({
        channel_id: album, sender_id: sender.id, media_type: "photo", caption: "Am See",
        storage_path_original: path, storage_path_thumbnail: path, processing_status: "ready",
      }),
    });
    const mediaId = media[0].id as string;
    const report = (token: string, extra: Record<string, unknown> = {}) =>
      invoke("feedback", token, { action: "send", client_id: `cr-${crypto.randomUUID()}`, kind: "content", media_id: mediaId, reason: "offensive", message: "", ...extra });

    // Not one's own, not one you cannot see, not without a valid reason.
    assertEquals((await report(s.accessToken)).status, 400, "own photo");
    assertEquals((await report(x.accessToken)).status, 400, "cannot see it");
    assertEquals((await report(m.accessToken, { reason: "x" })).status, 400, "bad reason");

    const sent = await report(m.accessToken, { message: "Bitte entfernen." });
    assertEquals(sent.status, 200, JSON.stringify(sent.body));

    // The Verwaltung: where it was, who sent it, and a picture.
    // deno-lint-ignore no-explicit-any
    const r = ((await invoke("feedback", o.accessToken, { action: "list" })).body.reports as any[]).find((y) => y.id === sent.body.id);
    assertEquals(r.kind, "content");
    assertEquals(r.report_reason, "offensive");
    assertEquals(r.message, "Anstößig oder verletzend\n\nBitte entfernen.");
    assertEquals(r.media_info.album, "CR Album");
    assertEquals(r.media_info.space, "CR Space");
    assertEquals(r.media_info.sender_name, "CR Sender");
    assertEquals(r.media_info.caption, "Am See");
    assertEquals(r.media_exists, true);
    assertEquals(r.media_info.snapshot_path, `${sent.body.id}/reported.jpg`, "a copy is kept with the report");
    const opsNote = (await svc(`user_notifications?user_id=eq.${ops.id}&select=title,body`)).body as { title: string; body: string }[];
    assertEquals(opsNote.map((n) => n.title), ["Foto gemeldet von CR Member"]);
    // The sender learns nothing about the report.
    assertEquals((await svc(`user_notifications?user_id=eq.${sender.id}&select=id`)).body, []);

    // Only the Verwaltung deletes.
    assertEquals((await invoke("feedback", m.accessToken, { action: "delete_media", id: sent.body.id })).status, 403);
    const del = await invoke("feedback", o.accessToken, { action: "delete_media", id: sent.body.id });
    assertEquals(del.status, 200, JSON.stringify(del.body));
    assertEquals((await svc(`media_items?id=eq.${mediaId}&select=id`)).body, [], "gone everywhere");
    const after = (await svc(`feedback_reports?id=eq.${sent.body.id}&select=status,done_by,media_id,media_info`)).body[0];
    assertEquals(after.status, "done");
    assertEquals(after.done_by, ops.id);
    assertEquals(after.media_id, null);
    assert(after.media_info.deleted_at);
    // The Verwaltung still sees what it was (Ernst 2026-12-07).
    // deno-lint-ignore no-explicit-any
    const listed = ((await invoke("feedback", o.accessToken, { action: "list" })).body.reports as any[]).find((y) => y.id === sent.body.id);
    assertEquals(listed.media_exists, false);
    assert(listed.media_thumb_url, "the kept copy is shown");
    const senderNote = (await svc(`user_notifications?user_id=eq.${sender.id}&select=title,body`)).body as { title: string; body: string }[];
    assertEquals(senderNote, [{ title: "Foto entfernt", body: "Das Smile-Team hat dein Foto aus CR Album entfernt, weil es gemeldet wurde." }]);
  } finally {
    await svc(`admin_users?user_id=eq.${ops.id}`, { method: "DELETE" });
    if (space) await deleteSpace(space);
    for (const u of [sender, member, stranger, ops]) await deleteUser(u.id).catch(() => {});
  }
});
