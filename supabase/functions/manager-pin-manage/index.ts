// Owner-only manager PIN setup and recovery.
// The operational browser session is not enough. The owner password is
// re-checked before the service role stores a new PIN hash.
// PIN, password, and elevation tokens are never written to logs.

import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-mlaiko-manager-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const userClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user?.email) return json({ error: "Unauthorized" }, 401);

  let body: { business_id?: string; password?: string; new_pin?: string } = {};
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid body" }, 400);
  }

  const businessId = body.business_id;
  const password = body.password;
  const newPin = body.new_pin;
  if (!businessId || !password || !newPin) {
    return json({ error: "business_id, password, and new_pin are required" }, 400);
  }
  if (!/^\d{6}$/.test(newPin)) {
    return json({ error: "manager PIN must be six digits" }, 400);
  }

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false },
  });
  const { data: business } = await admin
    .from("businesses")
    .select("owner_id")
    .eq("id", businessId)
    .maybeSingle();
  if (!business || business.owner_id !== userData.user.id) {
    return json({ error: "Forbidden" }, 403);
  }

  const verifier = createClient(SUPABASE_URL, ANON_KEY, {
    auth: { persistSession: false },
  });
  const { error: passwordError } = await verifier.auth.signInWithPassword({
    email: userData.user.email,
    password,
  });
  if (passwordError) return json({ error: "Owner verification failed" }, 403);

  const { error: setError } = await admin.rpc("manager_pin_set_verified", {
    p_business_id: businessId,
    p_owner_id: userData.user.id,
    p_new_pin: newPin,
  });
  if (setError) return json({ error: "PIN was not saved" }, 400);
  return json({ configured: true });
});
