// A video's first frame is up (2026-12-21): the phone uploads the poster to
// its thumbnail slot right after create-upload -- long before the video
// itself is converted and sent -- and calls this. The still unfinished row
// gets its storage_path_thumbnail, which wakes the members' devices
// (sync_notify, migration 0124); get-signed-media-urls then hands them the
// sharp frame instead of the blurry preview. complete-upload later sets the
// same path again (or the worker overwrites the file, upsert), so nothing
// else changes. Older apps ignore the thumbnail of an unfinished row.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders, jsonResponse } from "../_shared/cors.ts";
import { processedPaths } from "../_shared/media-paths.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ error: "method_not_allowed" }, 405);

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader) return jsonResponse({ error: "missing_authorization" }, 401);

  const supabaseAsUser = createClient(supabaseUrl, serviceRoleKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: userData, error: userError } = await supabaseAsUser.auth.getUser();
  if (userError || !userData.user) return jsonResponse({ error: "invalid_session" }, 401);

  let body: { media_item_id?: string };
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400);
  }
  if (!body.media_item_id) return jsonResponse({ error: "media_item_id_required" }, 400);

  const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey);
  const { data: item } = await supabaseAdmin
    .from("media_items")
    .select("id, media_type, storage_path_original, storage_path_thumbnail, processing_status")
    .eq("id", body.media_item_id)
    .eq("sender_id", userData.user.id)
    .maybeSingle();
  if (!item) return jsonResponse({ error: "media_item_not_found" }, 404);
  if (item.media_type !== "video") return jsonResponse({ error: "not_a_video" }, 400);
  // Already finished, or already announced: nothing to do.
  if (item.processing_status === "ready" || item.storage_path_thumbnail) return jsonResponse({ status: "ok" });

  // Only a frame that is really there -- a path to a missing file would
  // show the others an empty picture.
  const { thumbnailPath } = processedPaths(item.media_type, item.storage_path_original);
  const slash = thumbnailPath.lastIndexOf("/");
  const { data: listed } = await supabaseAdmin.storage
    .from("media-thumbnails")
    .list(thumbnailPath.slice(0, slash), { search: thumbnailPath.slice(slash + 1), limit: 1 });
  if (!(listed ?? []).some((o) => o.name === thumbnailPath.slice(slash + 1))) {
    return jsonResponse({ error: "poster_missing" }, 409);
  }

  const { error } = await supabaseAdmin
    .from("media_items")
    .update({ storage_path_thumbnail: thumbnailPath })
    .eq("id", item.id)
    .is("storage_path_thumbnail", null)
    .neq("processing_status", "ready");
  if (error) return jsonResponse({ error: "update_failed" }, 500);
  return jsonResponse({ status: "ok" });
});
