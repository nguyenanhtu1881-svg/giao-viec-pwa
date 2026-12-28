alter table public.profile_notifications drop constraint if exists profile_notifications_notification_type_check;
alter table public.profile_notifications add constraint profile_notifications_notification_type_check
check (notification_type = any (array['quotation_missing'::text,'external_part_order_pending'::text]));

create or replace function public.set_external_part_ordered(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_ordered boolean,
  p_order_price numeric default null,
  p_ordered_at timestamptz default null
) returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name,''));
  v_price numeric(14,2) := p_order_price;
  v_ordered_at timestamptz := coalesce(p_ordered_at,now());
  v_parts text;
  v_recipient uuid;
  v_plate text;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id=v_actor and p.role='employee' and p.active=true and p.work_role='parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được gửi thông tin đặt hàng.';
  end if;
  if v_part='' or char_length(v_part)>200 then raise exception 'Tên phụ tùng không hợp lệ.'; end if;
  if coalesce(p_ordered,false) and (v_price is null or v_price<=0) then
    raise exception 'Vui lòng nhập giá đặt hàng lớn hơn 0.';
  end if;
  if coalesce(p_ordered,false) and p_ordered_at is null then
    raise exception 'Vui lòng chọn thời gian đặt hàng.';
  end if;
  if not coalesce(p_ordered,false) then v_price:=null; end if;

  select i.received_by,i.plate_number into v_recipient,v_plate
  from public.vehicle_intakes i
  where i.id=p_vehicle_intake_id and i.status<>'closed'
  for update;
  if not found then raise exception 'Không tìm thấy hồ sơ xe đang mở.'; end if;

  select ep.external_parts into v_parts
  from public.vehicle_intake_external_parts ep
  where ep.vehicle_intake_id=p_vehicle_intake_id
  for update;
  if not found or not exists (
    select 1 from unnest(string_to_array(replace(coalesce(v_parts,''),chr(13),''),chr(10))) part
    where btrim(part)=v_part
  ) then raise exception 'Không tìm thấy phụ tùng trong yêu cầu mua ngoài hoặc xe đã đóng hồ sơ.'; end if;

  if coalesce(p_ordered,false) then
    insert into public.vehicle_intake_external_part_orders(
      vehicle_intake_id,part_name,is_ordered,order_price,ordered_at,ordered_by,
      advisor_ordered_at,advisor_ordered_by,updated_at
    ) values(p_vehicle_intake_id,v_part,true,v_price,v_ordered_at,v_actor,null,null,now())
    on conflict(vehicle_intake_id,part_name) do update set
      is_ordered=true,order_price=excluded.order_price,ordered_at=excluded.ordered_at,
      ordered_by=excluded.ordered_by,advisor_ordered_at=null,advisor_ordered_by=null,updated_at=now();
    insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,order_price,actor_id)
    values(p_vehicle_intake_id,v_part,'ordered',v_price,v_actor);
    if v_recipient is not null then
      insert into public.profile_notifications(
        recipient_id,vehicle_intake_id,notification_type,vehicle_plate,title,body
      ) values (
        v_recipient,p_vehicle_intake_id,'external_part_order_pending',coalesce(v_plate,''),
        'Có yêu cầu xác nhận đặt hàng phụ tùng',
        'Phụ tùng: '||v_part||' · Giá đặt: '||to_char(v_price,'FM999G999G999G990')||
        ' VNĐ · Thời gian đặt: '||to_char(v_ordered_at at time zone 'Asia/Ho_Chi_Minh','DD/MM/YYYY HH24:MI')
      );
    end if;
  else
    update public.vehicle_intake_external_part_orders
    set is_ordered=false,order_price=null,ordered_at=null,ordered_by=null,
        advisor_ordered_at=null,advisor_ordered_by=null,updated_at=now()
    where vehicle_intake_id=p_vehicle_intake_id and part_name=v_part and is_ordered=true;
    if not found then raise exception 'Phụ tùng chưa được gửi đặt hàng hoặc trạng thái đã thay đổi.'; end if;
    insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,actor_id)
    values(p_vehicle_intake_id,v_part,'order_undone',v_actor);
  end if;
end;
$function$;
revoke all on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) from public,anon;
grant execute on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) to authenticated;
