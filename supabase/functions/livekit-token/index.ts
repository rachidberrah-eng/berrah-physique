// BERRAH LIVE STUDY — gives a signed-in subscriber a LiveKit token for one study room.
// body: { room: "<slug>" }                 → join: camera (+ microphone only in "group" rooms), no screen share, no data
//       { room: "<slug>", preview: true }  → hidden, subscribe-only viewer for the discovery page cards (30 min)
//       { action: "close", room: "<slug>" } → teacher only: removes everyone from the LiveKit room
//       {}                                 → legacy call from the old study room page: room "qaa-physics"
// Room checks (subscription, ban, closed room) are done in the database by ls_token_check.
// Secrets (set by the owner in the Supabase dashboard): LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET.
import { createClient } from "npm:@supabase/supabase-js@2";
import { AccessToken, RoomServiceClient, TrackSource } from "npm:livekit-server-sdk@2.21.0";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const url = Deno.env.get("LIVEKIT_URL"), key = Deno.env.get("LIVEKIT_API_KEY"), secret = Deno.env.get("LIVEKIT_API_SECRET");
  if (!url || !key || !secret) return json({ error: "not_configured" }, 503);
  const auth = req.headers.get("Authorization") ?? "";
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } }, auth: { persistSession: false },
  });
  const { data: u } = await sb.auth.getUser(auth.replace(/^Bearer\s+/i, ""));
  if (!u?.user) return json({ error: "auth" }, 401);

  let body: { room?: string; preview?: boolean; action?: string } = {};
  try { body = await req.json(); } catch { body = {}; }
  const slug = typeof body.room === "string" && /^[a-z0-9-]{3,40}$/.test(body.room) ? body.room : "qaa-physics";

  const { data: chk } = await sb.rpc("ls_token_check", { p_slug: slug });
  if (!chk?.ok) return json({ error: chk?.error ?? "no_sub" }, 403);

  if (body.action === "close") {
    if (!chk.teacher) return json({ error: "forbidden" }, 403);
    try { await new RoomServiceClient(url.replace(/^wss?:/, "https:"), key, secret).deleteRoom(slug); } catch { /* room already empty */ }
    return json({ ok: true });
  }

  const name = chk.name || "تلميذ";
  if (body.preview) {
    const at = new AccessToken(key, secret, { identity: "preview-" + u.user.id, name, ttl: "30m" });
    at.addGrant({ room: slug, roomJoin: true, canSubscribe: true, canPublish: false, canPublishData: false, hidden: true });
    return json({ token: await at.toJwt(), url });
  }

  const sources = [TrackSource.CAMERA];
  if (chk.kind === "group") sources.push(TrackSource.MICROPHONE);
  const at = new AccessToken(key, secret, { identity: u.user.id, name, ttl: "4h" });
  at.addGrant({ room: slug, roomJoin: true, canSubscribe: true, canPublish: true, canPublishData: false, canPublishSources: sources });
  return json({ token: await at.toJwt(), url, kind: chk.kind });
});
