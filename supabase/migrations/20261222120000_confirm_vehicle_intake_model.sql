-- Advisor-confirmed vehicle model corrections; never change plate or other fields.
begin;
create function public.confirm_vehicle_intake_model(
  p_vehicle_intake_id uuid, p_expected_updated_at timestamptz, p_model text
) returns void language plpgsql security definer set search_path = '' as $$
declare v_actor uuid := auth.uid(); v_model text := btrim(coalesce(p_model,''));
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p where p.id=v_actor and p.active=true
      and p.role='employee' and p.work_role='intake'
  ) then raise exception 'Không có quyền cập nhật dòng xe.'; end if;
  if v_model='' or char_length(v_model)>120 then
    raise exception 'Dòng xe phải có từ 1 đến 120 ký tự.';
  end if;
  if p_expected_updated_at is null then raise exception 'Thiếu phiên bản hồ sơ.'; end if;
  update public.vehicle_intakes i set vehicle_model=v_model
  where i.id=p_vehicle_intake_id and i.received_by=v_actor
    and i.status<>'closed' and i.updated_at=p_expected_updated_at;
  if not found then raise exception 'Dữ liệu xe đã thay đổi hoặc không còn thuộc quyền phụ trách. Vui lòng tải lại.'; end if;
end;
$$;
revoke all on function public.confirm_vehicle_intake_model(uuid,timestamptz,text) from public,anon,authenticated;
grant execute on function public.confirm_vehicle_intake_model(uuid,timestamptz,text) to authenticated;
commit;
