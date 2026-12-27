// قاعة مراجعة الفيزياء — gives a signed-in subscriber a LiveKit token for the study-room camera.
// Camera only (no microphone, no screen share, no data), one room "qaa-physics", valid 4 hours.
// Secrets (set by the owner in the Supabase dashboard): LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET.
import { createClient } from "npm:@supabase/supabase-js@2";
import { AccessToken, TrackSource } from "npm:livekit-server-sdk@2.21.0";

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
  const { data: me } = await sb.rpc("study_me");
  if (!me?.ok) return json({ error: "no_sub" }, 403);
  const at = new AccessToken(key, secret, { identity: u.user.id, name: me.name ?? "تلميذ", ttl: "4h" });
  at.addGrant({
    room: "qaa-physics", roomJoin: true, canSubscribe: true, canPublish: true, canPublishData: false,
    canPublishSources: [TrackSource.CAMERA],
  });
  return json({ token: await at.toJwt(), url });
});
