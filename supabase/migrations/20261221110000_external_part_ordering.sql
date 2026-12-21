-- Track the separate "Đặt hàng" step for each externally requested part.
-- Ordering and purchase are independent states; purchase history remains untouched.
begin;

create table if not exists public.vehicle_intake_external_part_orders (
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  part_name text not null check (char_length(btrim(part_name)) between 1 and 200),
  is_ordered boolean not null default true,
  order_price numeric(14,2),
  ordered_at timestamptz,
  ordered_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (vehicle_intake_id, part_name),
  constraint external_part_order_price_check check (
    (is_ordered = false and order_price is null and ordered_at is null)
    or
    (is_ordered = true and order_price is not null and order_price > 0 and ordered_at is not null)
  )
);

-- Remove only the current order state when an advisor removes a part from
-- the request. The immutable order-event history is intentionally retained.
create or replace function public.prune_removed_external_part_orders()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.external_parts is distinct from old.external_parts then
    delete from public.vehicle_intake_external_part_orders o
    where o.vehicle_intake_id = new.id
      and not exists (
        select 1
        from unnest(string_to_array(replace(coalesce(new.external_parts,''), E'\r', ''), E'\n')) part
        where btrim(part) = o.part_name
      );
  end if;
  return new;
end;
$function$;

drop trigger if exists prune_removed_external_part_orders on public.vehicle_intakes;
create trigger prune_removed_external_part_orders
after update of external_parts on public.vehicle_intakes
for each row execute function public.prune_removed_external_part_orders();

create table if not exists public.vehicle_intake_external_part_order_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  part_name text not null check (char_length(btrim(part_name)) between 1 and 200),
  action text not null check (action in ('ordered','order_undone')),
  order_price numeric(14,2),
  actor_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists vehicle_intake_external_part_order_events_lookup_idx
  on public.vehicle_intake_external_part_order_events(vehicle_intake_id, part_name, created_at desc);

alter table public.vehicle_intake_external_part_orders enable row level security;
alter table public.vehicle_intake_external_part_order_events enable row level security;
revoke all on public.vehicle_intake_external_part_orders, public.vehicle_intake_external_part_order_events from public, anon, authenticated;

create or replace function public.set_external_part_ordered(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_ordered boolean,
  p_order_price numeric default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
  v_price numeric(14,2) := p_order_price;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được cập nhật trạng thái đặt hàng.';
  end if;
  if v_part = '' or char_length(v_part) > 200 then
    raise exception 'Tên phụ tùng không hợp lệ.';
  end if;
  if coalesce(p_ordered,false) and (v_price is null or v_price <= 0) then
    raise exception 'Vui lòng nhập giá đặt hàng lớn hơn 0.';
  end if;
  if not coalesce(p_ordered,false) then
    v_price := null;
  end if;

  -- Lock the vehicle row so an advisor edit/close cannot race this order update.
  perform 1 from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
    and i.status <> 'closed'
    and exists (
      select 1 from unnest(string_to_array(replace(coalesce(i.external_parts,''), E'\r', ''), E'\n')) part
      where btrim(part) = v_part
    )
  for update;
  if not found then
    raise exception 'Không tìm thấy phụ tùng trong yêu cầu mua ngoài hoặc xe đã đóng hồ sơ.';
  end if;

  if coalesce(p_ordered,false) then
    insert into public.vehicle_intake_external_part_orders(
      vehicle_intake_id, part_name, is_ordered, order_price, ordered_at, ordered_by, updated_at
    ) values (p_vehicle_intake_id, v_part, true, v_price, now(), v_actor, now())
    on conflict (vehicle_intake_id, part_name) do update
      set is_ordered = true, order_price = excluded.order_price,
          ordered_at = excluded.ordered_at, ordered_by = excluded.ordered_by,
          updated_at = now();
    insert into public.vehicle_intake_external_part_order_events(
      vehicle_intake_id, part_name, action, order_price, actor_id
    ) values (p_vehicle_intake_id, v_part, 'ordered', v_price, v_actor);
  else
    update public.vehicle_intake_external_part_orders
      set is_ordered = false, order_price = null, ordered_at = null,
          ordered_by = null, updated_at = now()
      where vehicle_intake_id = p_vehicle_intake_id
        and part_name = v_part and is_ordered = true;
    if not found then
      raise exception 'Phụ tùng chưa được đặt hàng hoặc trạng thái đã thay đổi ở thao tác khác.';
    end if;
    insert into public.vehicle_intake_external_part_order_events(
      vehicle_intake_id, part_name, action, actor_id
    ) values (p_vehicle_intake_id, v_part, 'order_undone', v_actor);
  end if;
end;
$function$;

revoke all on function public.set_external_part_ordered(uuid,text,boolean,numeric) from public, anon, authenticated;
grant execute on function public.set_external_part_ordered(uuid,text,boolean,numeric) to authenticated;

drop function if exists public.get_parts_clerk_external_parts_requests();
create function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  external_parts text,
  external_parts_purchased text[],
  advisor_name text,
  received_at timestamptz,
  purchase_events jsonb,
  order_records jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được xem yêu cầu mua ngoài.';
  end if;

  return query
  select i.id, i.plate_number, i.external_parts,
         i.external_parts_purchased, coalesce(p.full_name, 'Chưa rõ CVDV'),
         i.received_at,
         coalesce((
           select jsonb_agg(jsonb_build_object(
             'part_name', e.part_name, 'action', e.action,
             'actor_name', coalesce(actor.full_name, 'Tài khoản không còn hoạt động'),
             'created_at', e.created_at
           ) order by e.created_at desc, e.id desc)
           from public.vehicle_intake_external_part_events e
           left join public.profiles actor on actor.id = e.actor_id
           where e.vehicle_intake_id = i.id
         ), '[]'::jsonb),
         coalesce((
           select jsonb_agg(jsonb_build_object(
             'part_name', o.part_name, 'is_ordered', o.is_ordered,
             'order_price', o.order_price, 'ordered_at', o.ordered_at,
             'ordered_by_name', coalesce(actor.full_name, 'Tài khoản không còn hoạt động')
           ) order by o.part_name)
           from public.vehicle_intake_external_part_orders o
           left join public.profiles actor on actor.id = o.ordered_by
           where o.vehicle_intake_id = i.id and o.is_ordered = true
         ), '[]'::jsonb)
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and i.external_parts is not null and btrim(i.external_parts) <> ''
    and exists (
      select 1 from unnest(string_to_array(replace(i.external_parts, E'\r', ''), E'\n')) part
      where btrim(part) <> ''
    )
  order by i.received_at desc;
end;
$function$;

revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

commit;
