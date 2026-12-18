// رسائل براح — sends phone notifications (Web Push) for incoming calls and new messages.
// Called from the chat page with the signed-in user's session:
//   { action: "key" }                -> { publicKey }   (VAPID public key)
//   { type: "call", call_id }        -> pushes to the callee of a ringing call made by this user
//   { type: "message", message_id }  -> pushes to the other members of the chat (notifications on)
// The VAPID key pair is generated on first use and kept in public.push_config (service role only).
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

let keys: { public_key: string; private_key: string } | null = null;
async function vapid() {
  if (keys) return keys;
  let { data } = await admin.from("push_config").select("public_key, private_key").eq("id", 1).maybeSingle();
  if (!data) {
    const k = webpush.generateVAPIDKeys();
    await admin.from("push_config").insert({ id: 1, public_key: k.publicKey, private_key: k.privateKey });
    ({ data } = await admin.from("push_config").select("public_key, private_key").eq("id", 1).maybeSingle());
  }
  keys = data!;
  webpush.setVapidDetails("https://berrah.app", keys.public_key, keys.private_key);
  return keys;
}
async function nameOf(uid: string) {
  const { data } = await admin.rpc("chat_name_of", { p_uid: uid });
  return (data as string) || "مستخدم";
}
async function send(users: string[], payload: Record<string, unknown>, ttl: number) {
  if (!users.length) return 0;
  const { data: subs } = await admin.from("push_subscriptions").select("*").in("user_id", users);
  let ok = 0;
  await Promise.all((subs || []).map(async (s) => {
    try {
      await webpush.sendNotification(
        { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify(payload),
        { TTL: ttl, urgency: "high" },
      );
      ok++;
      await admin.from("push_subscriptions").update({ last_ok: new Date().toISOString() }).eq("endpoint", s.endpoint);
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await admin.from("push_subscriptions").delete().eq("endpoint", s.endpoint);
    }
  }));
  return ok;
}
function preview(m: { kind: string; body: string | null; file_name: string | null }) {
  if (m.kind === "image") return "🖼️ صورة" + (m.body ? " · " + m.body : "");
  if (m.kind === "file") return "📄 " + (m.file_name || "ملف");
  if (m.kind === "voice") return "🎤 رسالة صوتية";
  return (m.body || "").slice(0, 180);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const k = await vapid();
    const body = await req.json().catch(() => ({}));
    if (body.action === "key") return json({ publicKey: k.public_key });

    // Nightly clean-up (called by pg_cron with the token kept in push_config):
    // deletes chat images and voice notes older than N days from storage.
    if (body.action === "cleanup") {
      const { data: cfg } = await admin.from("push_config").select("cron_token").eq("id", 1).maybeSingle();
      if (!cfg?.cron_token || body.token !== cfg.cron_token) return json({ error: "forbidden" }, 403);
      const days = Math.max(30, Number(body.days) || 60);
      const before = new Date(Date.now() - days * 864e5).toISOString();
      let removed = 0;
      for (let round = 0; round < 20; round++) {
        const { data: rows } = await admin.from("chat_messages").select("id, file_path")
          .in("kind", ["image", "voice"]).not("file_path", "is", null).lt("created_at", before).limit(200);
        if (!rows || !rows.length) break;
        await admin.storage.from("chat-media").remove(rows.map((r) => r.file_path));
        await admin.from("chat_messages").update({ file_path: null }).in("id", rows.map((r) => r.id));
        removed += rows.length;
      }
      return json({ removed });
    }

    // TURN relay servers for calls (Metered Open Relay). Set the secrets
    // METERED_DOMAIN (e.g. berrah.metered.live) and METERED_API_KEY in Supabase → Edge Functions → Secrets.
    if (body.action === "ice") {
      // Option 1: a static Metered credential (secrets METERED_TURN_USERNAME + METERED_TURN_PASSWORD)
      const tu = Deno.env.get("METERED_TURN_USERNAME"), tp = Deno.env.get("METERED_TURN_PASSWORD");
      if (tu && tp) {
        return json({ iceServers: [
          { urls: "stun:stun.relay.metered.ca:80" },
          { urls: ["turn:global.relay.metered.ca:80", "turn:global.relay.metered.ca:80?transport=tcp",
                   "turn:global.relay.metered.ca:443", "turns:global.relay.metered.ca:443?transport=tcp"],
            username: tu, credential: tp },
        ] });
      }
      // Option 2: Metered REST API (secrets METERED_DOMAIN + METERED_API_KEY)
      const dom = Deno.env.get("METERED_DOMAIN"), key = Deno.env.get("METERED_API_KEY");
      if (!dom || !key) return json({ iceServers: [] });
      try {
        const r = await fetch(`https://${dom}/api/v1/turn/credentials?apiKey=${encodeURIComponent(key)}`);
        const list = r.ok ? await r.json() : [];
        return json({ iceServers: Array.isArray(list) ? list : [] });
      } catch (_) {
        return json({ iceServers: [] });
      }
    }

    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(token);
    const me = u?.user?.id;
    if (!me) return json({ error: "not_logged_in" }, 401);

    if (body.type === "call") {
      const { data: c } = await admin.from("chat_calls").select("*").eq("id", body.call_id).maybeSingle();
      if (!c || c.caller !== me || c.status !== "ringing") return json({ sent: 0 });
      const n = await send([c.callee], {
        type: "call", call_id: c.id, chat_id: c.chat_id,
        title: (c.kind === "video" ? "🎥 " : "📞 ") + (await nameOf(me)),
        body: c.kind === "video" ? "مكالمة فيديو واردة — اضغط للرد" : "مكالمة صوتية واردة — اضغط للرد",
      }, 45);
      return json({ sent: n });
    }

    if (body.type === "message") {
      const { data: m } = await admin.from("chat_messages").select("*").eq("id", body.message_id).maybeSingle();
      if (!m || m.sender !== me || m.deleted || Date.now() - new Date(m.created_at).getTime() > 120000) {
        return json({ sent: 0 });
      }
      const { data: chat } = await admin.from("chats").select("kind, title").eq("id", m.chat_id).maybeSingle();
      const { data: mem } = await admin.from("chat_members").select("user_id")
        .eq("chat_id", m.chat_id).eq("notify", true).neq("user_id", me);
      const sender = await nameOf(me);
      const title = chat?.kind === "dm" ? sender : (chat?.title || "رسائل براح");
      const text = (chat?.kind === "group" ? sender.split(" ")[0] + ": " : "") + preview(m);
      const n = await send((mem || []).map((x) => x.user_id), { type: "msg", chat_id: m.chat_id, title, body: text }, 3600);
      return json({ sent: n });
    }
    return json({ error: "bad_request" }, 400);
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
