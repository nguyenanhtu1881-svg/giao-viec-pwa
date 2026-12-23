import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });
const allowedRoles = new Set(["intake", "technician", "parts_clerk", "manager", "warehouse"]);
const alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

function randomCode(length = 5) {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  return Array.from(bytes, value => alphabet[value % alphabet.length]).join("");
}
async function hashAnswer(id: string, answer: string) {
  const input = new TextEncoder().encode(id + ":" + answer.toUpperCase() + ":" + serviceRoleKey);
  const digest = await crypto.subtle.digest("SHA-256", input);
  return Array.from(new Uint8Array(digest), value => value.toString(16).padStart(2, "0")).join("");
}
function captchaSvg(answer: string) {
  const lines = Array.from({ length: 5 }, (_, i) =>
    `<path d="M${i * 43} ${8 + Math.floor(Math.random() * 36)} Q ${20 + i * 31} ${Math.floor(Math.random() * 48)} ${45 + i * 38} ${Math.floor(Math.random() * 48)}" stroke="#9aa9bd" stroke-width="1.4" fill="none"/>`
  ).join("");
  const letters = [...answer].map((char, i) =>
    `<text x="${24 + i * 31}" y="${38 + Math.floor(Math.random() * 8)}" transform="rotate(${Math.floor(Math.random() * 25) - 12} ${24 + i * 31} 30)" font-family="Arial,sans-serif" font-size="27" font-weight="700" fill="#173f70">${char}</text>`
  ).join("");
  return `<svg xmlns="http://www.w3.org/2000/svg" width="190" height="58" viewBox="0 0 190 58"><rect width="190" height="58" rx="8" fill="#f3f6fa"/>${lines}${letters}</svg>`;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: Record<string, unknown>;
  try { body = await request.json(); }
  catch { return json({ error: "Yêu cầu không hợp lệ." }, 400); }

  if (body.action === "captcha") {
    const code = randomCode();
    const id = crypto.randomUUID();
    const { error } = await admin.from("signup_captcha_challenges").insert({
      id,
      answer_hash: await hashAnswer(id, code),
      expires_at: new Date(Date.now() + 5 * 60 * 1000).toISOString(),
    });
    if (error) {
      console.error("Could not create signup CAPTCHA", error.message);
      return json({ error: "Chưa tạo được mã xác nhận. Vui lòng thử lại." }, 503);
    }
    await admin.from("signup_captcha_challenges")
      .delete().lt("expires_at", new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString());
    return json({ challenge_id: id, image_svg: captchaSvg(code) });
  }

  if (body.action !== "register") return json({ error: "Yêu cầu không hợp lệ." }, 400);
  const fullName = typeof body.full_name === "string" ? body.full_name.trim() : "";
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  const password = typeof body.password === "string" ? body.password : "";
  const workRole = typeof body.requested_work_role === "string" ? body.requested_work_role : "";
  const challengeId = typeof body.challenge_id === "string" ? body.challenge_id : "";
  const captchaAnswer = typeof body.captcha_answer === "string" ? body.captcha_answer.trim().toUpperCase() : "";

  if (!fullName || fullName.length > 100 ||
      !/^[a-z0-9][a-z0-9._-]{2,31}$/.test(username) ||
      password.length < 6 || password.length > 128 ||
      !allowedRoles.has(workRole) ||
      !/^[0-9a-f-]{36}$/i.test(challengeId) ||
      !/^[2-9A-HJ-NP-Z]{5}$/.test(captchaAnswer)) {
    return json({ error: "Vui lòng kiểm tra lại thông tin đăng ký." }, 400);
  }

  const { data: challenge, error: challengeError } = await admin
    .from("signup_captcha_challenges")
    .select("id,answer_hash,expires_at,attempts,consumed_at")
    .eq("id", challengeId)
    .maybeSingle();
  if (challengeError || !challenge || challenge.consumed_at ||
      new Date(challenge.expires_at).getTime() <= Date.now() || challenge.attempts >= 5) {
    return json({ error: "Mã xác nhận đã hết hạn hoặc không hợp lệ. Vui lòng lấy mã mới." }, 400);
  }

  const suppliedHash = await hashAnswer(challengeId, captchaAnswer);
  if (suppliedHash !== challenge.answer_hash) {
    await admin.from("signup_captcha_challenges")
      .update({ attempts: challenge.attempts + 1 })
      .eq("id", challengeId).is("consumed_at", null).lt("attempts", 5);
    return json({ error: "Mã xác nhận chưa đúng. Vui lòng thử mã mới." }, 400);
  }

  const { data: claimed, error: claimError } = await admin
    .from("signup_captcha_challenges")
    .update({ consumed_at: new Date().toISOString() })
    .eq("id", challengeId).is("consumed_at", null)
    .gt("expires_at", new Date().toISOString()).lt("attempts", 5)
    .select("id").maybeSingle();
  if (claimError || !claimed) {
    return json({ error: "Mã xác nhận đã được sử dụng. Vui lòng lấy mã mới." }, 400);
  }

  const { data: existing, error: lookupError } = await admin
    .from("profiles").select("id").eq("username", username).maybeSingle();
  if (lookupError) {
    console.error("Signup username lookup failed", lookupError.message);
    return json({ error: "Hệ thống đăng ký đang bận. Vui lòng thử lại." }, 503);
  }
  if (existing) return json({ error: "Tên tài khoản đã được sử dụng. Vui lòng chọn tên khác." }, 409);

  // Supabase Auth requires an email identifier. This non-deliverable reserved
  // address is generated internally; staff never need to provide an email.
  const internalEmail = username + "@accounts.hdmn.invalid";
  const { data, error } = await admin.auth.admin.createUser({
    email: internalEmail,
    password,
    email_confirm: true,
    user_metadata: { full_name: fullName, username, requested_work_role: workRole },
  });
  if (error || !data.user) {
    console.error("Username-based signup failed", error?.message || "No user returned");
    const message = error?.message?.toLowerCase().includes("already") ?
      "Tên tài khoản đã được sử dụng. Vui lòng chọn tên khác." :
      "Chưa tạo được tài khoản. Vui lòng kiểm tra thông tin và thử lại.";
    return json({ error: message }, 400);
  }
  return json({ success: true, message: "Đăng ký thành công. Tài khoản đang chờ quản lý kích hoạt." });
});
