-- Isolate externally requested parts from vehicle_intakes so technicians cannot
-- read parts data through row-level access or vehicle_intakes Realtime payloads.
begin;

create table if not exists public.vehicle_intake_external_parts (
  vehicle_intake_id uuid primary key references public.vehicle_intakes(id) on delete cascade,
  external_parts text,
  external_parts_purchased text[] not null default '{}'::text[],
  updated_at timestamptz not null default now(),
  constraint vehicle_intake_external_parts_length_check
    check (external_parts is null or char_length(external_parts) <= 2000)
);

-- Preserve all existing requests and purchase state before removing legacy columns.
insert into public.vehicle_intake_external_parts(
  vehicle_intake_id, external_parts, external_parts_purchased, updated_at
)
select i.id, i.external_parts, coalesce(i.external_parts_purchased, '{}'::text[]), i.updated_at
from public.vehicle_intakes i
where i.external_parts is not null
   or coalesce(cardinality(i.external_parts_purchased), 0) > 0
on conflict (vehicle_intake_id) do update
set external_parts = excluded.external_parts,
    external_parts_purchased = excluded.external_parts_purchased,
    updated_at = excluded.updated_at;

alter table public.vehicle_intake_external_parts enable row level security;
revoke all on public.vehicle_intake_external_parts from public, anon, authenticated;
grant select on public.vehicle_intake_external_parts to authenticated;

drop policy if exists vehicle_intake_external_parts_authorized_read
  on public.vehicle_intake_external_parts;
create policy vehicle_intake_external_parts_authorized_read
on public.vehicle_intake_external_parts
for select to authenticated
using (
  exists (
    select 1
    from public.profiles p
    join public.vehicle_intakes i on i.id = vehicle_intake_external_parts.vehicle_intake_id
    where p.id = auth.uid()
      and p.active = true
      and (
        p.role = 'admin'
        or (
          p.role = 'employee'
          and (
            p.work_role in ('manager', 'warehouse')
            or (p.work_role = 'intake' and i.received_by = auth.uid())
          )
        )
      )
  )
);

-- A single role-checked RPC supplies the parts clerk queue without granting
-- the parts clerk broad direct SELECT access to the new table.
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
language plpgsql stable security definer set search_path = ''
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
  select i.id, i.plate_number, ep.external_parts,
         ep.external_parts_purchased, coalesce(p.full_name, 'Chưa rõ CVDV'),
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
  join public.vehicle_intake_external_parts ep on ep.vehicle_intake_id = i.id
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and ep.external_parts is not null and btrim(ep.external_parts) <> ''
    and exists (
      select 1
      from unnest(string_to_array(replace(ep.external_parts, E'\r', ''), E'\n')) part
      where btrim(part) <> ''
    )
  order by i.received_at desc;
end;
$function$;
revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

-- Move advisor updates to the isolated table while retaining compare-and-set
-- protection on the parent vehicle row.
drop function if exists public.update_vehicle_intake_advisor_details(uuid, timestamptz, boolean, timestamptz, text);
create function public.update_vehicle_intake_advisor_details(
  p_vehicle_intake_id uuid,
  p_expected_updated_at timestamptz,
  p_is_urgent boolean,
  p_expected_delivery_at timestamptz,
  p_external_parts text
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_parts text := nullif(btrim(p_external_parts), '');
  v_updated_at timestamptz;
  v_purchased text[];
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'intake'
  ) then
    raise exception 'Chỉ cố vấn dịch vụ đang hoạt động mới được cập nhật thông tin xe.';
  end if;
  if p_expected_updated_at is null then
    raise exception 'Thiếu phiên bản dữ liệu. Vui lòng tải lại hồ sơ trước khi lưu.';
  end if;
  if v_parts is not null and char_length(v_parts) > 2000 then
    raise exception 'Danh sách phụ tùng không được vượt quá 2.000 ký tự.';
  end if;

  update public.vehicle_intakes i
  set is_urgent = coalesce(p_is_urgent, false),
      expected_delivery_at = p_expected_delivery_at
  where i.id = p_vehicle_intake_id
    and i.received_by = v_actor
    and i.status <> 'closed'
    and i.updated_at = p_expected_updated_at
  returning i.updated_at into v_updated_at;

  if not found then
    raise exception 'Dữ liệu xe đã thay đổi hoặc xe không còn thuộc quyền phụ trách. Nội dung chưa được lưu; vui lòng tải lại và đối chiếu.';
  end if;

  select coalesce(array_agg(old_part), '{}'::text[])
    into v_purchased
  from public.vehicle_intake_external_parts ep,
       unnest(ep.external_parts_purchased) old_part
  where ep.vehicle_intake_id = p_vehicle_intake_id
    and exists (
      select 1
      from unnest(string_to_array(replace(coalesce(v_parts,''), E'\r', ''), E'\n')) new_part
      where btrim(new_part) = old_part
    );

  insert into public.vehicle_intake_external_parts(
    vehicle_intake_id, external_parts, external_parts_purchased, updated_at
  )
  values (p_vehicle_intake_id, v_parts, coalesce(v_purchased, '{}'::text[]), clock_timestamp())
  on conflict (vehicle_intake_id) do update
    set external_parts = excluded.external_parts,
        external_parts_purchased = excluded.external_parts_purchased,
        updated_at = excluded.updated_at;
end;
$function$;
revoke all on function public.update_vehicle_intake_advisor_details(uuid, timestamptz, boolean, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_advisor_details(uuid, timestamptz, boolean, timestamptz, text)
  to authenticated;

-- Purchase-state changes now update only the isolated parts table.
create or replace function public.set_external_part_purchased(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_purchased boolean
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
  v_action text := case when coalesce(p_purchased, false) then 'purchased' else 'purchase_undone' end;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được cập nhật trạng thái mua hàng.';
  end if;
  if v_part = '' or char_length(v_part) > 200 then
    raise exception 'Tên phụ tùng không hợp lệ.';
  end if;

  -- Serialize purchase updates with advisor edits and vehicle closure.
  perform 1 from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id and i.status <> 'closed'
  for update;
  if not found then
    raise exception 'Không tìm thấy hồ sơ xe đang mở.';
  end if;

  update public.vehicle_intake_external_parts ep
  set external_parts_purchased = case
    when coalesce(p_purchased, false) then
      case when v_part = any(ep.external_parts_purchased)
        then ep.external_parts_purchased
        else array_append(ep.external_parts_purchased, v_part) end
    else array_remove(ep.external_parts_purchased, v_part)
  end,
  updated_at = clock_timestamp()
  from public.vehicle_intakes i
  where ep.vehicle_intake_id = p_vehicle_intake_id
    and i.id = ep.vehicle_intake_id
    and i.status <> 'closed'
    and exists (
      select 1
      from unnest(string_to_array(replace(coalesce(ep.external_parts,''), E'\r', ''), E'\n')) part
      where btrim(part) = v_part
    )
    and (coalesce(p_purchased, false) is distinct from (v_part = any(ep.external_parts_purchased)));

  if not found then
    raise exception 'Không tìm thấy phụ tùng cần cập nhật hoặc trạng thái đã được thay đổi ở thao tác khác.';
  end if;

  insert into public.vehicle_intake_external_part_events(
    vehicle_intake_id, part_name, action, actor_id
  ) values (p_vehicle_intake_id, v_part, v_action, v_actor);
end;
$function$;
revoke all on function public.set_external_part_purchased(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.set_external_part_purchased(uuid, text, boolean) to authenticated;

-- Ordering validates against the isolated active request and locks the parent
-- vehicle to serialize order/purchase actions with advisor edits and closure.
create or replace function public.set_external_part_ordered(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_ordered boolean,
  p_order_price numeric default null
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
  v_price numeric(14,2) := p_order_price;
  v_parts text;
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
  if not coalesce(p_ordered,false) then v_price := null; end if;

  perform 1 from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id and i.status <> 'closed'
  for update;
  if not found then
    raise exception 'Không tìm thấy hồ sơ xe đang mở.';
  end if;

  select ep.external_parts into v_parts
  from public.vehicle_intake_external_parts ep
  where ep.vehicle_intake_id = p_vehicle_intake_id
  for update;
  if not found or not exists (
    select 1
    from unnest(string_to_array(replace(coalesce(v_parts,''), E'\r', ''), E'\n')) part
    where btrim(part) = v_part
  ) then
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
revoke all on function public.set_external_part_ordered(uuid,text,boolean,numeric) from public,anon,authenticated;
grant execute on function public.set_external_part_ordered(uuid,text,boolean,numeric) to authenticated;

-- Read the active request list only for authorized intake/warehouse/management
-- roles. The parts clerk continues using its narrower dedicated queue RPC.
create or replace function public.get_vehicle_intake_external_parts()
returns table (
  vehicle_intake_id uuid,
  external_parts text,
  external_parts_purchased text[]
)
language plpgsql stable security definer set search_path = ''
as $function$
declare v_actor uuid := auth.uid(); v_role text; v_work_role text;
begin
  select p.role, p.work_role into v_role, v_work_role
  from public.profiles p where p.id = v_actor and p.active = true;
  if v_actor is null or not found or not (
    v_role = 'admin'
    or (v_role = 'employee' and v_work_role in ('intake','warehouse','manager'))
  ) then
    raise exception 'Bạn không có quyền xem danh sách phụ tùng mua ngoài.';
  end if;

  return query
  select ep.vehicle_intake_id, ep.external_parts, ep.external_parts_purchased
  from public.vehicle_intake_external_parts ep
  join public.vehicle_intakes i on i.id = ep.vehicle_intake_id
  where v_role = 'admin'
     or v_work_role in ('warehouse','manager')
     or i.received_by = v_actor;
end;
$function$;
revoke all on function public.get_vehicle_intake_external_parts() from public, anon, authenticated;
grant execute on function public.get_vehicle_intake_external_parts() to authenticated;

-- The parts-order pruning trigger follows the new source of truth.
drop trigger if exists prune_removed_external_part_orders on public.vehicle_intakes;
create or replace function public.prune_removed_external_part_orders()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.external_parts is distinct from old.external_parts then
    delete from public.vehicle_intake_external_part_orders o
    where o.vehicle_intake_id = new.vehicle_intake_id
      and not exists (
        select 1
        from unnest(string_to_array(replace(coalesce(new.external_parts,''), E'\r', ''), E'\n')) part
        where btrim(part) = o.part_name
      );
  end if;
  return new;
end;
$function$;
drop trigger if exists prune_removed_external_part_orders
  on public.vehicle_intake_external_parts;
create trigger prune_removed_external_part_orders
after update of external_parts on public.vehicle_intake_external_parts
for each row execute function public.prune_removed_external_part_orders();

-- Realtime is enabled only on the protected table; RLS excludes technicians.
do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'vehicle_intake_external_parts'
     ) then
    alter publication supabase_realtime add table public.vehicle_intake_external_parts;
  end if;
end;
$publication$;

-- Remove legacy index/constraint dependencies before dropping the sensitive columns.
drop index if exists public.vehicle_intakes_external_parts_pending_idx;
alter table public.vehicle_intakes
  drop constraint if exists vehicle_intakes_external_parts_length_check;

-- After migration and RPC cutover, the sensitive columns no longer exist on
-- the broadly readable vehicle row and therefore cannot enter its Realtime payload.
alter table public.vehicle_intakes
  drop column if exists external_parts,
  drop column if exists external_parts_purchased;

commit;
