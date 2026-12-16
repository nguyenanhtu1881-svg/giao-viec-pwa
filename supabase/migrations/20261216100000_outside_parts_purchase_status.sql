-- Track outside-purchase parts individually so warehouse, advisors, and managers share the same purchase status.
begin;

alter table public.vehicle_intakes
  add column if not exists outside_parts_purchased text[] not null default '{}';

alter table public.vehicle_intakes
  drop constraint if exists vehicle_intakes_outside_parts_purchased_check;
alter table public.vehicle_intakes
  add constraint vehicle_intakes_outside_parts_purchased_check
  check (
    cardinality(outside_parts_purchased) <= 20
    and array_position(outside_parts_purchased, null) is null
    and outside_parts_purchased <@ outside_parts
  );

create or replace function public.sync_outside_parts_purchased()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.outside_parts is distinct from old.outside_parts then
    new.outside_parts_purchased := array(
      select x
      from unnest(coalesce(new.outside_parts_purchased, '{}'::text[])) as u(x)
      where x = any(new.outside_parts)
      order by x
    );
  end if;
  return new;
end;
$function$;

drop trigger if exists vehicle_intakes_sync_outside_parts_purchased on public.vehicle_intakes;
create trigger vehicle_intakes_sync_outside_parts_purchased
before update of outside_parts on public.vehicle_intakes
for each row execute function public.sync_outside_parts_purchased();

create or replace function public.set_outside_part_purchased(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_is_purchased boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_work_role text;
  v_parts text[];
  v_purchased text[];
  v_part text := nullif(btrim(p_part_name), '');
begin
  select p.role, p.work_role
    into v_role, v_work_role
  from public.profiles p
  where p.id = v_actor and p.active = true;

  if not found or v_actor is null then
    raise exception 'Tài khoản không hoạt động.';
  end if;

  if not (
    v_role = 'admin'
    or (v_role = 'employee' and v_work_role = 'warehouse')
  ) then
    raise exception 'Chỉ nhân viên kho hoặc Admin được cập nhật trạng thái mua hàng.';
  end if;

  if v_part is null or char_length(v_part) > 120 then
    raise exception 'Tên phụ tùng không hợp lệ.';
  end if;

  select i.outside_parts, i.outside_parts_purchased
    into v_parts, v_purchased
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id and i.status <> 'closed'
  for update;

  if not found then
    raise exception 'Không tìm thấy xe đang sửa chữa hoặc hồ sơ đã đóng.';
  end if;

  if not (v_part = any(v_parts)) then
    raise exception 'Phụ tùng không còn trong danh sách cần mua.';
  end if;

  if p_is_purchased then
    v_purchased := array(select distinct x from unnest(coalesce(v_purchased, '{}'::text[]) || array[v_part]) x order by x);
  else
    v_purchased := array(select x from unnest(coalesce(v_purchased, '{}'::text[])) x where x <> v_part);
  end if;

  update public.vehicle_intakes
  set outside_parts_purchased = v_purchased
  where id = p_vehicle_intake_id;
end;
$function$;

drop function if exists public.get_outside_parts_purchase_queue();

create function public.get_outside_parts_purchase_queue()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  vehicle_model text,
  outside_parts text[],
  outside_parts_purchased text[],
  advisor_name text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_work_role text;
begin
  select p.role, p.work_role
    into v_role, v_work_role
  from public.profiles p
  where p.id = v_actor and p.active = true;

  if not found or v_actor is null or not (
    v_role = 'admin'
    or (v_role = 'employee' and v_work_role = 'warehouse')
  ) then
    raise exception 'Chỉ nhân viên kho hoặc Admin được xem danh sách phụ tùng mua ngoài.';
  end if;

  return query
  select i.id, i.plate_number, i.vehicle_model, i.outside_parts,
         i.outside_parts_purchased,
         coalesce(p.full_name, 'Chưa rõ CVDV')
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and cardinality(i.outside_parts) > 0
  order by i.received_at asc, i.plate_number;
end;
$function$;

revoke all on function public.set_outside_part_purchased(uuid,text,boolean) from public, anon, authenticated;
grant execute on function public.set_outside_part_purchased(uuid,text,boolean) to authenticated;
revoke all on function public.get_outside_parts_purchase_queue() from public, anon, authenticated;
grant execute on function public.get_outside_parts_purchase_queue() to authenticated;

commit;
