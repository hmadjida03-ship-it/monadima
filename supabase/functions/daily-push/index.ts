import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const cronSecret = Deno.env.get("CRON_SECRET");

if (!supabaseUrl || !serviceRoleKey || !cronSecret) {
  throw new Error("Missing required Supabase function secrets.");
}

const supabase = createClient(supabaseUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false }
});

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-cron-secret",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS"
};

function toBase64Url(bytes: Uint8Array) {
  let binary = "";
  bytes.forEach(byte => { binary += String.fromCharCode(byte); });
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function fromBase64Url(value: string) {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/");
  const padded = base64.padEnd(Math.ceil(base64.length / 4) * 4, "=");
  return Uint8Array.from(atob(padded), char => char.charCodeAt(0));
}

async function getVapidKeys() {
  const { data: existing, error } = await supabase
    .from("webpush_vapid_keys")
    .select("public_key, private_key")
    .eq("id", 1)
    .maybeSingle();

  if (error) throw error;
  if (existing) return existing;

  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"]
  );
  const publicJwk = await crypto.subtle.exportKey("jwk", pair.publicKey);
  const publicBytes = new Uint8Array(65);
  publicBytes[0] = 4;
  publicBytes.set(fromBase64Url(publicJwk.x!), 1);
  publicBytes.set(fromBase64Url(publicJwk.y!), 33);
  const keys = {
    public_key: toBase64Url(publicBytes),
    private_key: publicJwk.d!
  };

  const { error: insertError } = await supabase
    .from("webpush_vapid_keys")
    .insert({ id: 1, ...keys });
  if (!insertError) return keys;

  const { data: raced, error: readError } = await supabase
    .from("webpush_vapid_keys")
    .select("public_key, private_key")
    .eq("id", 1)
    .single();
  if (readError) throw insertError;
  return raced;
}

Deno.serve(async request => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    if (request.method === "GET") {
      const keys = await getVapidKeys();
      return Response.json({ publicKey: keys.public_key }, { headers: corsHeaders });
    }

    if (request.method !== "POST" || request.headers.get("x-cron-secret") !== cronSecret) {
      return Response.json({ error: "Unauthorized" }, { status: 401, headers: corsHeaders });
    }

    const keys = await getVapidKeys();
    webpush.setVapidDetails("mailto:notifications@munadhama.app", keys.public_key, keys.private_key);
    const { data: subscriptions, error } = await supabase.rpc("claim_due_push_notifications");
    if (error) throw error;

    const results = await Promise.all((subscriptions || []).map(async subscription => {
      try {
        await webpush.sendNotification(
          {
            endpoint: subscription.endpoint,
            keys: { p256dh: subscription.p256dh, auth: subscription.auth }
          },
          JSON.stringify({
            title: subscription.title || "منظّمة 🌸",
            body: subscription.body || "حان وقت تذكيرك اليومي. خطوة صغيرة تكفي!",
            url: subscription.url || "./"
          })
        );
        return { sent: true };
      } catch (error) {
        const statusCode = Number((error as { statusCode?: number }).statusCode);
        console.error("Push delivery failed with status:", statusCode || "unknown");
        if (statusCode === 404 || statusCode === 410) {
          const { error: deleteError } = await supabase
            .from("push_subscriptions")
            .delete()
            .eq("endpoint", subscription.endpoint);
          if (deleteError) console.error("Could not remove expired push subscription:", deleteError.message);
        } else {
          const { error: updateError } = await supabase.from("push_subscriptions")
            .update({ last_sent_on: null })
            .eq("endpoint", subscription.endpoint);
          if (updateError) console.error("Could not reschedule failed push subscription:", updateError.message);
        }
        return { sent: false };
      }
    }));

    return Response.json({
      sent: results.filter(result => result.sent).length,
      failed: results.filter(result => !result.sent).length
    }, { headers: corsHeaders });
  } catch (error) {
    console.error("Daily push failed:", error);
    return Response.json({ error: "Daily push failed." }, { status: 500, headers: corsHeaders });
  }
});
