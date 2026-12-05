import { createClient } from "npm:@supabase/supabase-js@2";

const url = Deno.env.get("SUPABASE_URL")!;
const secretKeys = Deno.env.get("SUPABASE_SECRET_KEYS");
const serviceKey = secretKeys
  ? JSON.parse(secretKeys).default
  : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const token = request.headers.get("x-intake-cleanup-token");
  if (!token) return json({ error: "Unauthorized" }, 401);

  const { data: allowed, error: authError } = await admin.rpc("verify_vehicle_cleanup_token", { p_token: token });
  if (authError || allowed !== true) return json({ error: "Unauthorized" }, 401);

  const cutoff = new Date(Date.now() - 45 * 24 * 60 * 60 * 1000).toISOString();
  let removed = 0;
  let offset = 0;
  const pageSize = 100;

  while (true) {
    const { data: rows, error } = await admin
      .from("vehicle_intakes")
      .select("id,image_path")
      .lt("received_at", cutoff)
      .order("received_at", { ascending: true })
      .range(offset, offset + pageSize - 1);
    if (error) return json({ error: "Could not list expired intake records" }, 500);
    if (!rows?.length) break;

    const { error: storageError } = await admin.storage
      .from("vehicle-intakes")
      .remove(rows.map((row) => row.image_path));
    if (storageError) return json({ error: "Could not remove expired intake photos" }, 500);

    const { error: deleteError } = await admin
      .from("vehicle_intakes")
      .delete()
      .in("id", rows.map((row) => row.id));
    if (deleteError) return json({ error: "Could not remove expired intake records" }, 500);

    removed += rows.length;
    if (rows.length < pageSize) break;
    // Keep offset at zero because each successful batch removes its rows.
  }

  return json({ removed, cutoff });
});
