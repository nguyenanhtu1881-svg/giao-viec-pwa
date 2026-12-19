import { createClient } from "npm:@supabase/supabase-js@2";
import { corsHeaders } from "npm:@supabase/supabase-js@2/cors";
import webpush from "npm:web-push@3.6.7";
import { isValidPushRecipientList, isValidPushSubscription } from "./validation.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const publishableKeys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
const publicApiKey = publishableKeys.default ?? Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...corsHeaders, "Content-Type": "application/json" },
});

async function vapidConfig() {
  const { data: existing, error } = await admin.rpc("get_web_push_vapid_config");
  if (error) throw error;
  if (existing?.public_key && existing?.private_key) return existing;
  const generated = webpush.generateVAPIDKeys();
  const { data, error: storeError } = await admin.rpc("store_web_push_vapid_config", {
    p_public_key: generated.publicKey,
    p_private_key: generated.privateKey,
  });
  if (storeError) throw storeError;
  return data;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = request.headers.get("Authorization");
  if (!authorization) return json({ error: "Unauthorized" }, 401);
  const userClient = createClient(url, publicApiKey, {
    auth: { persistSession: false },
    global: { headers: { Authorization: authorization } },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  const user = userData?.user;
  if (userError || !user) return json({ error: "Unauthorized" }, 401);

  const { data: profile } = await admin.from("profiles").select("role,work_role,active").eq("id", user.id).maybeSingle();
  if (!profile?.active) return json({ error: "Account is inactive" }, 403);

  let body: Record<string, unknown>;
  try { body = await request.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  if (body.action === "public-key") {
    try {
      const config = await vapidConfig();
      return json({ publicKey: config.public_key });
    } catch (error) {
      console.error(error);
      return json({ error: "Push setup failed" }, 500);
    }
  }

  if (body.action === "register-subscription") {
    const subscription = body.subscription;
    if (!isValidPushSubscription(subscription)) {
      return json({ error: "Invalid or unsupported push subscription endpoint" }, 400);
    }
    const value = subscription;
    const { error } = await admin.from("push_subscriptions").upsert({
      endpoint: value.endpoint as string,
      profile_id: user.id,
      subscription: value,
    }, { onConflict: "endpoint" });
    if (error) {
      console.error("Push subscription registration failed", error);
      return json({ error: "Could not register push subscription" }, 500);
    }
    return json({ registered: true });
  }

  // Workshop managers may notify technicians for vehicle dispatch only.
  // General task notifications remain restricted to administrators.
  const isWorkshopManager = profile.role === "employee" && profile.work_role === "manager";
  if (profile.role !== "admin" && !(isWorkshopManager && body.action === "vehicle-assigned")) {
    return json({ error: "Access denied" }, 403);
  }
  let recipientIds: string[] = [];
  let title = "Giao Việc";
  let message = "Bạn có phân công mới.";

  if (body.action === "task-assigned" && typeof body.task_id === "string") {
    const [{ data: task }, { data: assignees }] = await Promise.all([
      admin.from("tasks").select("title").eq("id", body.task_id).maybeSingle(),
      admin.from("task_assignees").select("employee_id,profile:profiles!task_assignees_employee_id_fkey!inner(active)").eq("task_id", body.task_id).eq("profile.active", true),
    ]);
    if (!task || !assignees?.length) return json({ error: "Task or recipients not found" }, 404);
    recipientIds = assignees.map((x) => x.employee_id);
    title = "Bạn được giao công việc";
    message = task.title;
  } else if (body.action === "vehicle-assigned" && typeof body.vehicle_intake_id === "string") {
    const [{ data: vehicle }, { data: assignees }] = await Promise.all([
      admin.from("vehicle_intakes").select("plate_number").eq("id", body.vehicle_intake_id).maybeSingle(),
      admin.from("vehicle_intake_technicians").select("technician_id,profile:profiles!vehicle_intake_technicians_technician_id_fkey!inner(active)").eq("vehicle_intake_id", body.vehicle_intake_id).eq("profile.active", true).is("unassigned_at", null),
    ]);
    if (!vehicle || !assignees?.length) return json({ error: "Vehicle or recipients not found" }, 404);
    const activeAssignedIds = assignees.map((x) => x.technician_id);
    if (body.recipient_ids !== undefined) {
      const requested = body.recipient_ids;
      if (!isValidPushRecipientList(requested, activeAssignedIds)) {
        return json({ error: "Invalid vehicle notification recipients" }, 400);
      }
      recipientIds = requested;
    } else {
      recipientIds = activeAssignedIds;
    }
    title = "Xe mới được phân công";
    message = vehicle.plate_number ?? "Mở app để xem chi tiết";
  } else {
    return json({ error: "Unsupported action" }, 400);
  }

  const { data: subscriptions, error: subError } = await admin
    .from("push_subscriptions").select("endpoint,profile_id,subscription").in("profile_id", recipientIds);
  if (subError) return json({ error: "Could not load push subscriptions" }, 500);
  if (!subscriptions?.length) return json({ sent: 0, expired: 0, invalid: 0, failed: 0 });

  try {
    const config = await vapidConfig();
    webpush.setVapidDetails("mailto:admin@giaoviet.app", config.public_key, config.private_key);
  } catch (error) {
    console.error(error);
    return json({ error: "Push credentials unavailable" }, 500);
  }

  let sent = 0;
  let expired = 0;
  let invalid = 0;
  let failed = 0;
  await Promise.all(subscriptions.map(async (item) => {
    if (!isValidPushSubscription(item.subscription)) {
      const { error } = await admin.from("push_subscriptions").delete().eq("endpoint", item.endpoint).eq("profile_id", item.profile_id).eq("subscription", JSON.stringify(item.subscription));
      if (error) {
        failed += 1;
        console.error("Could not remove invalid push subscription", error);
      } else invalid += 1;
      return;
    }
    try {
      await webpush.sendNotification(item.subscription, JSON.stringify({ title, body: message, url: "./" }), { TTL: 86400 });
      sent += 1;
    } catch (error) {
      const statusCode = (error as { statusCode?: number })?.statusCode;
      if (statusCode === 404 || statusCode === 410) {
        const { error: deleteError } = await admin.from("push_subscriptions").delete().eq("endpoint", item.endpoint).eq("profile_id", item.profile_id).eq("subscription", JSON.stringify(item.subscription));
        if (deleteError) {
          failed += 1;
          console.error("Could not remove expired push subscription", statusCode, deleteError);
        } else expired += 1;
      } else {
        failed += 1;
        console.error("Web push delivery failed", statusCode, error);
      }
    }
  }));
  return json({ sent, expired, invalid, failed });
});
