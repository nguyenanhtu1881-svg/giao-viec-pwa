import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: Record<string, unknown>;
  try { body = await request.json(); } catch { return json({ error: "Thông tin đăng nhập không hợp lệ." }, 400); }
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  const password = typeof body.password === "string" ? body.password : "";
  if (!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(username) || password.length < 1 || password.length > 1024) {
    return json({ error: "Tên tài khoản hoặc mật khẩu không đúng." }, 401);
  }

  const { data: profile, error: lookupError } = await admin
    .from("profiles")
    .select("email")
    .eq("username", username)
    .maybeSingle();
  if (lookupError || !profile?.email) {
    // Keep the response identical for unknown usernames and wrong passwords.
    return json({ error: "Tên tài khoản hoặc mật khẩu không đúng." }, 401);
  }

  const authResponse = await fetch(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: anonKey },
    body: JSON.stringify({ email: profile.email, password }),
  });
  const authBody = await authResponse.json().catch(() => ({}));
  if (!authResponse.ok) {
    return json({ error: "Tên tài khoản hoặc mật khẩu không đúng." }, 401);
  }
  return json({
    access_token: authBody.access_token,
    refresh_token: authBody.refresh_token,
    expires_in: authBody.expires_in,
    expires_at: authBody.expires_at,
    token_type: authBody.token_type,
    user: authBody.user,
  });
});
