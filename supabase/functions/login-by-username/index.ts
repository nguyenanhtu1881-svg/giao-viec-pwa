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
const invalidCredentials = () => json({ error: "Tên tài khoản hoặc mật khẩu không đúng." }, 401);
const loginUnavailable = () =>
  json({ error: "Hệ thống đăng nhập đang bận. Vui lòng thử lại sau." }, 503);

async function recordFailure(username: string): Promise<boolean> {
  const { error } = await admin.rpc("record_username_login_failure", { p_username: username });
  if (error) {
    console.error("Could not record failed username login", error.message);
    return false;
  }
  return true;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return json({ error: "Thông tin đăng nhập không hợp lệ." }, 400);
  }
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  const password = typeof body.password === "string" ? body.password : "";
  if (!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(username) || password.length < 1 || password.length > 1024) {
    return invalidCredentials();
  }

  // Throttle by normalized username. The check and mutations are server-side
  // RPCs restricted to service_role; no client can inspect or clear counters.
  const { data: blocked, error: limitError } = await admin.rpc(
    "is_username_login_blocked",
    { p_username: username },
  );
  if (limitError) {
    console.error("Username login rate-limit check failed", limitError.message);
    return loginUnavailable();
  }
  if (blocked === true) {
    return json({ error: "Tài khoản tạm khóa đăng nhập do nhập sai nhiều lần. Vui lòng thử lại sau 15 phút." }, 429);
  }

  const { data: profile, error: lookupError } = await admin
    .from("profiles")
    .select("email")
    .eq("username", username)
    .maybeSingle();
  if (lookupError) {
    console.error("Username login profile lookup failed", lookupError.message);
    return loginUnavailable();
  }
  if (!profile?.email) {
    if (!await recordFailure(username)) return loginUnavailable();
    // Keep the response identical for unknown usernames and wrong passwords.
    return invalidCredentials();
  }

  const authResponse = await fetch(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: anonKey },
    body: JSON.stringify({ email: profile.email, password }),
  });
  const authBody = await authResponse.json().catch(() => ({}));
  if (!authResponse.ok) {
    if (!await recordFailure(username)) return loginUnavailable();
    return invalidCredentials();
  }

  const { error: clearError } = await admin.rpc("clear_username_login_failures", {
    p_username: username,
  });
  if (clearError) console.error("Could not clear successful username login failures", clearError.message);

  return json({
    access_token: authBody.access_token,
    refresh_token: authBody.refresh_token,
    expires_in: authBody.expires_in,
    expires_at: authBody.expires_at,
    token_type: authBody.token_type,
    user: authBody.user,
  });
});
