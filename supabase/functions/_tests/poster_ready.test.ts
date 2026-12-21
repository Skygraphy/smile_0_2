// A video's sharp first frame reaches the others before the video
// (2026-12-21): poster-ready sets storage_path_thumbnail on the unfinished
// row, only for the sender and only if the file is really there.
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

Deno.test("poster-ready: first frame shown before the video is finished", async () => {
  const { url, anonKey } = requireEnv();
  const owner = await createThrowawayUser("poster");
  const other = await createThrowawayUser("posterx");
  let space: string | undefined;
  try {
    await ensureProfile(owner.id, "Poster Owner");
    await ensureProfile(other.id, "Poster Other");
    const { accessToken } = await accessTokenFor(owner.email);
    const { accessToken: otherToken } = await accessTokenFor(other.email);
    space = await createSpace(accessToken, "Poster Space");
    const album = await createChannel(accessToken, space, "Poster Album");

    const created = await invoke("create-upload", accessToken, {
      channel_id: album, media_type: "video", mime_type: "video/mp4", file_extension: "mp4",
      file_size_bytes: 16, client_encoded: true,
    });
    assertEquals(created.status, 200, JSON.stringify(created.body));
    const { media_item_id: id, thumb_path, thumb_token } = created.body;

    // Not uploaded yet: refused, nothing set.
    const early = await invoke("poster-ready", accessToken, { media_item_id: id });
    assertEquals(early.status, 409, JSON.stringify(early.body));

    const put = await fetch(`${url}/storage/v1/object/upload/sign/media-thumbnails/${thumb_path}?token=${thumb_token}`, {
      method: "PUT",
      headers: { apikey: anonKey, "Content-Type": "image/jpeg" },
      body: new Uint8Array(16),
    });
    assertEquals(put.status, 200);

    // Someone else can't announce it.
    const foreign = await invoke("poster-ready", otherToken, { media_item_id: id });
    assertEquals(foreign.status, 404);

    const ok = await invoke("poster-ready", accessToken, { media_item_id: id });
    assertEquals(ok.status, 200, JSON.stringify(ok.body));
    const { body: rows } = await svc(`media_items?id=eq.${id}&select=processing_status,storage_path_thumbnail`);
    assertEquals(rows[0].storage_path_thumbnail, thumb_path);
    assertEquals(rows[0].processing_status, "uploaded", "still unfinished");

    // The feed now signs the frame for the unfinished row.
    const feed = await invoke("get-signed-media-urls", accessToken, { channel_id: album });
    const item = (feed.body.items as { id: string; thumbnail_url: string | null; processing_status: string }[])
      .find((i) => i.id === id);
    assertEquals(typeof item?.thumbnail_url, "string");

    // Twice is fine.
    assertEquals((await invoke("poster-ready", accessToken, { media_item_id: id })).status, 200);
  } finally {
    if (space) await deleteSpace(space);
    await deleteUser(owner.id);
    await deleteUser(other.id);
  }
});
