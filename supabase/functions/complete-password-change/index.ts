import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const verifier = createClient(supabaseUrl, anonKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const token = (request.headers.get("Authorization") || "").match(/^Bearer\\s+(.+)$/i)?.[1];
  if (!token) return json({ error: "Phiên đăng nhập không hợp lệ." }, 401);

  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData.user?.email) return json({ error: "Phiên đăng nhập không hợp lệ." }, 401);

  let body: Record<string, unknown>;
  try { body = await request.json(); } catch { return json({ error: "Dữ liệu yêu cầu không hợp lệ." }, 400); }
  const currentPassword = typeof body.current_password === "string" ? body.current_password : "";
  const newPassword = typeof body.new_password === "string" ? body.new_password : "";
  if (!currentPassword || newPassword.length < 8 || newPassword.length > 1024 || currentPassword === newPassword) {
    return json({ error: "Mật khẩu hiện tại hoặc mật khẩu mới không hợp lệ." }, 400);
  }

  // A valid access token alone is not proof that the user changed the temporary
  // password. Verify the supplied current password before changing Auth state.
  const { error: verifyError } = await verifier.auth.signInWithPassword({
    email: authData.user.email,
    password: currentPassword,
  });
  if (verifyError) return json({ error: "Mật khẩu hiện tại không chính xác." }, 401);

  const { error: updateError } = await admin.auth.admin.updateUserById(authData.user.id, {
    password: newPassword,
  });
  if (updateError) return json({ error: "Không cập nhật được mật khẩu. Vui lòng thử lại." }, 400);

  const { error: profileError } = await admin.from("profiles")
    .update({ must_change_password: false }).eq("id", authData.user.id);
  if (profileError) {
    console.error("Password changed but mandatory-change flag update failed", profileError.message);
    return json({ error: "Mật khẩu đã đổi nhưng chưa cập nhật được trạng thái tài khoản. Vui lòng liên hệ Admin để hoàn tất." }, 500);
  }

  return json({ success: true });
});
