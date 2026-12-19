-- Extend completed vehicle intake retention from 45 to 90 days.
-- The cleanup Edge Function supplies the same 90-day cutoff when claiming rows.
create or replace function public.finalize_vehicle_intake_cleanup(
  p_vehicle_intake_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  delete from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
    and i.cleanup_claim_token = p_claim_token
    and i.cleanup_claimed_at is not null
    and i.status = 'closed'
    and i.closed_at is not null
    and i.closed_at <= now() - interval '90 days'
    and i.cleanup_storage_removed_at is not null
    and not exists (
      select 1 from public.vehicle_intake_technicians a
      where a.vehicle_intake_id = i.id
        and a.unassigned_at is null
        and a.status <> 'completed'
    );

  if not found then
    raise exception 'Không thể hoàn tất xóa hồ sơ: chưa đủ 90 ngày, chưa xác nhận xóa toàn bộ ảnh hoặc quyền nhận giữ đã hết hiệu lực.';
  end if;
end;
$function$;

revoke all on function public.finalize_vehicle_intake_cleanup(uuid, uuid) from public, anon, authenticated;
grant execute on function public.finalize_vehicle_intake_cleanup(uuid, uuid) to service_role;
