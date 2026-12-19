-- Keep an auditable timestamp for every external part purchase and undo.
begin;

create table if not exists public.vehicle_intake_external_part_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  part_name text not null check (char_length(btrim(part_name)) between 1 and 200),
  action text not null check (action in ('purchased','purchase_undone')),
  actor_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists vehicle_intake_external_part_events_lookup_idx
  on public.vehicle_intake_external_part_events(vehicle_intake_id, part_name, created_at desc);

alter table public.vehicle_intake_external_part_events enable row level security;
revoke all on public.vehicle_intake_external_part_events from public, anon, authenticated;

-- Replace the RPC to expose only the event history attached to the parts-clerk queue.
drop function if exists public.get_parts_clerk_external_parts_requests();
create function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  external_parts text,
  external_parts_purchased text[],
  advisor_name text,
  received_at timestamptz,
  purchase_events jsonb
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
             'part_name', e.part_name,
             'action', e.action,
             'actor_name', coalesce(actor.full_name, 'Tài khoản không còn hoạt động'),
             'created_at', e.created_at
           ) order by e.created_at desc, e.id desc)
           from public.vehicle_intake_external_part_events e
           left join public.profiles actor on actor.id = e.actor_id
           where e.vehicle_intake_id = i.id
         ), '[]'::jsonb)
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and i.external_parts is not null and btrim(i.external_parts) <> ''
    and exists (
      select 1
      from unnest(string_to_array(replace(i.external_parts, E'\\r', ''), E'\\n')) part
      where btrim(part) <> ''
    )
  order by i.received_at desc;
end;
$function$;

revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

-- Record only real state transitions. A retry or stale double-click does not
-- create duplicate audit entries.
create or replace function public.set_external_part_purchased(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_purchased boolean
)
returns void
language plpgsql
security definer
set search_path = ''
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

  update public.vehicle_intakes i
  set external_parts_purchased = case
    when coalesce(p_purchased, false) then
      case when v_part = any(i.external_parts_purchased)
        then i.external_parts_purchased
        else array_append(i.external_parts_purchased, v_part) end
    else array_remove(i.external_parts_purchased, v_part)
  end
  where i.id = p_vehicle_intake_id
    and i.status <> 'closed'
    and exists (
      select 1
      from unnest(string_to_array(replace(coalesce(i.external_parts,''), E'\\r', ''), E'\\n')) part
      where btrim(part) = v_part
    )
    and (coalesce(p_purchased, false) is distinct from (v_part = any(i.external_parts_purchased)));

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

commit;
