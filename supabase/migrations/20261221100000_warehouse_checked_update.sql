-- Prevent stale warehouse edits from overwriting another operator's changes.
begin;
create function public.set_vehicle_intake_warehouse_status_checked(
  p_vehicle_intake_id uuid,
  p_stock_status text,
  p_missing_parts_note text,
  p_quotation_status text,
  p_expected_stock text,
  p_expected_note text,
  p_expected_quotation text
) returns void language plpgsql security definer set search_path = '' as $$
declare
  v_stock text;
  v_note text;
  v_quote text;
begin
  if auth.uid() is null or not public.is_active_warehouse_staff() then
    raise exception 'Chỉ Thủ kho đang hoạt động mới được cập nhật trạng thái kho.';
  end if;
  perform 1 from public.vehicle_intakes where id=p_vehicle_intake_id and status <> 'closed' for update;
  if not found then raise exception 'Không tìm thấy xe đang sửa chữa hoặc hồ sơ đã đóng.'; end if;
  select stock_status,missing_parts_note,quotation_status into v_stock,v_note,v_quote
    from public.vehicle_intake_warehouse_status where vehicle_intake_id=p_vehicle_intake_id for update;
  if not found then v_stock:='pending'; v_note:=null; v_quote:='unknown'; end if;
  if (p_stock_status is not null and
      (v_stock is distinct from p_expected_stock or v_note is distinct from p_expected_note))
     or (p_quotation_status is not null and v_quote is distinct from p_expected_quotation) then
    raise exception 'Trạng thái kho đã thay đổi ở nơi khác. Vui lòng đối chiếu và tải lại trước khi lưu.';
  end if;
  perform public.set_vehicle_intake_warehouse_status(p_vehicle_intake_id,p_stock_status,p_missing_parts_note,p_quotation_status);
end;
$$;
revoke all on function public.set_vehicle_intake_warehouse_status_checked(uuid,text,text,text,text,text,text) from public,anon;
grant execute on function public.set_vehicle_intake_warehouse_status_checked(uuid,text,text,text,text,text,text) to authenticated;
-- Only the checked wrapper may be called by clients; its owner can still call the internal function.
revoke execute on function public.set_vehicle_intake_warehouse_status(uuid,text,text,text) from authenticated,anon,public;
commit;
