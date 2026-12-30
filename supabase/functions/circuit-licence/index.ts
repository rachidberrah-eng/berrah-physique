// Berrah Circuit licence server: signs licences with Ed25519. The private key is created here on first use
// and kept in Supabase Vault; it never leaves the server. The program only holds the public key.
import { createClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const db = createClient(URL_, SERVICE, { auth: { persistSession: false } });

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });

const b64u = (a: Uint8Array) => btoa(String.fromCharCode(...a)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const enc = new TextEncoder();

let keyCache: { priv: CryptoKey; pub: string } | null = null;
async function signingKey() {
  if (keyCache) return keyCache;
  let { data: jwkText } = await db.rpc("circuit_srv_signing_key");
  if (!jwkText) {
    const kp = await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"]) as CryptoKeyPair;
    const jwk = await crypto.subtle.exportKey("jwk", kp.privateKey);
    const r = await db.rpc("circuit_srv_set_signing_key", { p_jwk: JSON.stringify(jwk) });
    if (r.error) throw new Error("key store failed");
    jwkText = r.data;                      // the stored one wins if two requests raced
  }
  const jwk = JSON.parse(jwkText);
  const priv = await crypto.subtle.importKey("jwk", jwk, { name: "Ed25519" }, false, ["sign"]);
  keyCache = { priv, pub: jwk.x };
  return keyCache;
}

async function sign(payload: unknown): Promise<string> {
  const { priv } = await signingKey();
  const body = enc.encode(JSON.stringify(payload));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, priv, body));
  return b64u(body) + "." + b64u(sig);
}

async function rpc(fn: string, args: Record<string, unknown>) {
  const { data, error } = await db.rpc(fn, args);
  if (error) { console.error(fn, error.message); return { ok: false, error: "server" }; }
  return data as Record<string, unknown>;
}

// returns the signed licence (and the device secret on first sign-in)
async function withLicence(r: Record<string, unknown>) {
  if (!r?.ok) return json({ ok: false, error: r?.error ?? "server", devices: r?.devices });
  const out: Record<string, unknown> = { ok: true, token: await sign(r.lic) };
  if (r.secret) out.secret = r.secret;
  return json(out);
}

const str = (v: unknown, max = 200) => (typeof v === "string" ? v.slice(0, max) : "");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return json({ ok: false, error: "bad_request" }, 400); }
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "?";
  const device = str(b.device, 100), secret = str(b.secret, 100), name = str(b.name, 80), platform = str(b.platform, 20);

  try {
    switch (b.action) {
      case "pubkey": return json({ ok: true, pub: (await signingKey()).pub });
      case "policy": {
        const r = await rpc("circuit_srv_policy", {});
        return r.ok ? json({ ok: true, token: await sign(r.pol) }) : json(r);
      }
      case "signin": {               // web: the berrah.app session proves the account
        const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
        const { data, error } = await db.auth.getUser(jwt);
        if (error || !data?.user) return json({ ok: false, error: "login" });
        return withLicence(await rpc("circuit_srv_signin", { p_uid: data.user.id, p_device: device, p_name: name, p_platform: platform }));
      }
      case "refresh": return withLicence(await rpc("circuit_srv_refresh", { p_device: device, p_secret: secret }));
      case "activate": return withLicence(await rpc("circuit_srv_activate", { p_device: device, p_secret: secret, p_key: str(b.key, 60), p_ip: ip }));
      case "devices": return json(await rpc("circuit_srv_devices", { p_device: device, p_secret: secret }));
      case "remove_device": return json(await rpc("circuit_srv_remove_device", { p_device: device, p_secret: secret, p_target: str(b.target, 100) }));
      case "link_start": return json(await rpc("circuit_srv_link_start", { p_device: device, p_name: name, p_platform: platform }));
      case "link_poll": return withLicence(await rpc("circuit_srv_link_poll", { p_code: str(b.code, 12), p_secret: secret }));
      default: return json({ ok: false, error: "action" }, 400);
    }
  } catch (e) {
    console.error(e);
    return json({ ok: false, error: "server" }, 500);
  }
});
