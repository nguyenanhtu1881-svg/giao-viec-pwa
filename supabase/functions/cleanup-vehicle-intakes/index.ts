import { createClient } from "npm:@supabase/supabase-js@2";

const url = Deno.env.get("SUPABASE_URL")!;
const secretKeys = Deno.env.get("SUPABASE_SECRET_KEYS");
const serviceKey = secretKeys
  ? JSON.parse(secretKeys).default
  : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const errorText = (error: unknown) =>
  error instanceof Error ? error.message : String(error ?? "Unknown cleanup error");

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const token = request.headers.get("x-intake-cleanup-token");
    if (!token) return json({ error: "Unauthorized" }, 401);

    const { data: allowed, error: authError } = await admin.rpc("verify_vehicle_cleanup_token", { p_token: token });
  if (authError || allowed !== true) return json({ error: "Unauthorized" }, 401);

  const cutoff = new Date(Date.now() - 90 * 24 * 60 * 60 * 1000).toISOString();
  const { data: rows, error: claimError } = await admin.rpc("claim_expired_vehicle_intakes", {
    p_cutoff: cutoff,
    p_limit: 100,
  });

  if (claimError) return json({ error: "Could not claim eligible vehicle intake records" }, 500);

  let removed = 0;
  const failures: Array<{ id: string; error: string }> = [];

  for (const row of rows ?? []) {
    try {
      if (!row.storage_removed_at) {
        const { data: attachments, error: attachmentError } = await admin
          .from("vehicle_intake_attachments")
          .select("storage_path")
          .eq("vehicle_intake_id", row.vehicle_intake_id);

        if (attachmentError) throw attachmentError;

        const storagePaths = [
          row.image_path,
          ...(attachments ?? []).map((attachment) => attachment.storage_path),
        ].filter((path): path is string => typeof path === "string" && path.length > 0);

        if (storagePaths.length > 0) {
          const { error: storageError } = await admin.storage
            .from("vehicle-intakes")
            .remove(storagePaths);

          if (storageError) throw storageError;
        }

        const { error: markError } = await admin.rpc("mark_vehicle_intake_storage_removed", {
          p_vehicle_intake_id: row.vehicle_intake_id,
          p_claim_token: row.claim_token,
        });
        if (markError) throw markError;
      }

      const { error: finalizeError } = await admin.rpc("finalize_vehicle_intake_cleanup", {
        p_vehicle_intake_id: row.vehicle_intake_id,
        p_claim_token: row.claim_token,
      });
      if (finalizeError) throw finalizeError;

      removed += 1;
    } catch (error) {
      const message = errorText(error);
      failures.push({ id: row.vehicle_intake_id, error: message });

      try {
        const { error: releaseError } = await admin.rpc("release_vehicle_intake_cleanup_claim", {
          p_vehicle_intake_id: row.vehicle_intake_id,
          p_claim_token: row.claim_token,
          p_error: message,
        });
        if (releaseError) console.error("Could not release vehicle cleanup claim", row.vehicle_intake_id, releaseError);
      } catch (releaseError) {
        console.error("Could not release vehicle cleanup claim after network failure", row.vehicle_intake_id, releaseError);
      }
    }
  }

    return json({ removed, failed: failures.length, failures, cutoff });
  } catch (error) {
    console.error("Vehicle intake cleanup request failed", error);
    return json({ error: "Vehicle intake cleanup could not be completed" }, 500);
  }
});
