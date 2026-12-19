import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

function makeTemporaryPassword() {
  const bytes = crypto.getRandomValues(new Uint8Array(24));
  const value = btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
  return `Tmp!${value}9a`;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = request.headers.get("Authorization") || "";
  const token = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json({ error: "Bạn cần đăng nhập bằng tài khoản Admin." }, 401);

  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "Phiên đăng nhập không hợp lệ." }, 401);

  const { data: actor, error: actorError } = await admin
    .from("profiles").select("id, role, active").eq("id", authData.user.id).maybeSingle();
  if (actorError || !actor || actor.role !== "admin" || actor.active !== true) {
    return json({ error: "Chỉ Admin đang hoạt động mới được cấp lại mật khẩu." }, 403);
  }

  let body: Record<string, unknown>;
  try { body = await request.json(); } catch { return json({ error: "Dữ liệu yêu cầu không hợp lệ." }, 400); }
  const targetId = typeof body.user_id === "string" ? body.user_id : "";
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(targetId)) {
    return json({ error: "Tài khoản cần cấp lại mật khẩu không hợp lệ." }, 400);
  }
  if (targetId === actor.id) return json({ error: "Vui lòng dùng chức năng Đổi mật khẩu cho tài khoản của chính bạn." }, 400);

  const { data: target, error: targetError } = await admin
    .from("profiles").select("id,full_name,active").eq("id", targetId).maybeSingle();
  if (targetError || !target) return json({ error: "Không tìm thấy tài khoản nhân viên." }, 404);

  const temporaryPassword = makeTemporaryPassword();
  const { error: updateAuthError } = await admin.auth.admin.updateUserById(targetId, {
    password: temporaryPassword,
  });
  if (updateAuthError) return json({ error: "Không thể cấp lại mật khẩu. Vui lòng thử lại." }, 500);

  const { error: profileError } = await admin.from("profiles")
    .update({ must_change_password: true }).eq("id", targetId);
  if (profileError) {
    // Do not return the new credential if the mandatory-change flag was not saved.
    return json({ error: "Mật khẩu đã được đặt lại nhưng chưa bật được yêu cầu đổi mật khẩu. Hãy thử cấp lại lần nữa hoặc liên hệ quản trị hệ thống." }, 500);
  }

  return json({
    temporary_password: temporaryPassword,
    message: "Đã cấp mật khẩu tạm thời. Nhân viên phải đổi mật khẩu trước khi sử dụng app.",
  });
});
