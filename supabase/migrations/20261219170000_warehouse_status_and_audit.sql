-- Separate warehouse stock-issue and quotation checks with immutable audit history.
begin;

create table public.vehicle_intake_warehouse_status (
  vehicle_intake_id uuid primary key references public.vehicle_intakes(id) on delete cascade,
  stock_status text not null default 'pending'
    check (stock_status in ('pending','full','partial')),
  missing_parts_note text,
  quotation_status text not null default 'unknown'
    check (quotation_status in ('unknown','available','missing')),
  updated_by uuid references public.profiles(id),
  updated_at timestamptz not null default now(),
  constraint warehouse_partial_requires_note
    check (stock_status <> 'partial' or nullif(btrim(missing_parts_note),'') is not null),
  constraint warehouse_nonpartial_clears_note
    check (stock_status = 'partial' or missing_parts_note is null)
);

create table public.vehicle_intake_warehouse_status_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  field_name text not null check (field_name in ('stock_status','quotation_status')),
  old_value text,
  new_value text not null,
  note text,
  actor_id uuid references public.profiles(id),
  actor_name text not null,
  created_at timestamptz not null default now()
);

create index vehicle_intake_warehouse_events_vehicle_created_idx
  on public.vehicle_intake_warehouse_status_events(vehicle_intake_id, created_at desc, id desc);

alter table public.vehicle_intake_warehouse_status enable row level security;
alter table public.vehicle_intake_warehouse_status_events enable row level security;

create policy "warehouse status visible to warehouse managers and owning advisors"
on public.vehicle_intake_warehouse_status
for select to authenticated
using (
  public.is_active_warehouse_staff()
  or public.is_admin()
  or public.is_active_workshop_manager()
  or public.is_intake_owner_of_vehicle(vehicle_intake_id)
);

create policy "warehouse status history visible to warehouse managers and owning advisors"
on public.vehicle_intake_warehouse_status_events
for select to authenticated
using (
  public.is_active_warehouse_staff()
  or public.is_admin()
  or public.is_active_workshop_manager()
  or public.is_intake_owner_of_vehicle(vehicle_intake_id)
);

grant select on public.vehicle_intake_warehouse_status to authenticated;
grant select on public.vehicle_intake_warehouse_status_events to authenticated;

create or replace function public.set_vehicle_intake_warehouse_status(
  p_vehicle_intake_id uuid,
  p_stock_status text default null,
  p_missing_parts_note text default null,
  p_quotation_status text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_received_by uuid;
  v_old public.vehicle_intake_warehouse_status%rowtype;
  v_stock text;
  v_note text;
  v_quotation text;
begin
  if v_actor is null or not public.is_active_warehouse_staff() then
    raise exception 'Chỉ Thủ kho đang hoạt động mới được cập nhật trạng thái kho.';
  end if;
  if p_stock_status is null and p_quotation_status is null then
    raise exception 'Không có trạng thái nào được yêu cầu cập nhật.';
  end if;
  if p_stock_status is not null and p_stock_status not in ('full','partial') then
    raise exception 'Trạng thái xuất phụ tùng không hợp lệ.';
  end if;
  if p_quotation_status is not null and p_quotation_status not in ('available','missing') then
    raise exception 'Trạng thái báo giá không hợp lệ.';
  end if;
  if p_missing_parts_note is not null and char_length(btrim(p_missing_parts_note)) > 2000 then
    raise exception 'Ghi chú phụ tùng thiếu không được vượt quá 2.000 ký tự.';
  end if;
  if p_stock_status = 'partial' and nullif(btrim(p_missing_parts_note),'') is null then
    raise exception 'Xuất một phần phải ghi rõ phụ tùng còn thiếu.';
  end if;
  if p_stock_status is null and p_missing_parts_note is not null then
    raise exception 'Chỉ được ghi chú phụ tùng thiếu khi cập nhật trạng thái xuất.';
  end if;

  select i.received_by into v_received_by
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id and i.status <> 'closed'
  for update;
  if not found then
    raise exception 'Không tìm thấy xe đang sửa chữa hoặc hồ sơ đã đóng.';
  end if;

  insert into public.vehicle_intake_warehouse_status(vehicle_intake_id)
  values(p_vehicle_intake_id)
  on conflict(vehicle_intake_id) do nothing;

  select * into v_old
  from public.vehicle_intake_warehouse_status
  where vehicle_intake_id = p_vehicle_intake_id
  for update;

  v_stock := coalesce(p_stock_status,v_old.stock_status);
  v_note := case
    when p_stock_status = 'full' then null
    when p_stock_status = 'partial' then nullif(btrim(p_missing_parts_note),'')
    else v_old.missing_parts_note
  end;
  v_quotation := coalesce(p_quotation_status,v_old.quotation_status);

  if p_stock_status is not null and p_stock_status is distinct from v_old.stock_status then
    insert into public.vehicle_intake_warehouse_status_events(
      vehicle_intake_id,field_name,old_value,new_value,note,actor_id,actor_name
    ) values (
      p_vehicle_intake_id,'stock_status',v_old.stock_status,v_stock,v_note,v_actor,(select p.full_name from public.profiles p where p.id=v_actor)
    );
  elsif p_stock_status = 'partial' and v_note is distinct from v_old.missing_parts_note then
    insert into public.vehicle_intake_warehouse_status_events(
      vehicle_intake_id,field_name,old_value,new_value,note,actor_id,actor_name
    ) values (
      p_vehicle_intake_id,'stock_status',v_old.stock_status,v_stock,v_note,v_actor,(select p.full_name from public.profiles p where p.id=v_actor)
    );
  end if;

  if p_quotation_status is not null and p_quotation_status is distinct from v_old.quotation_status then
    insert into public.vehicle_intake_warehouse_status_events(
      vehicle_intake_id,field_name,old_value,new_value,note,actor_id,actor_name
    ) values (
      p_vehicle_intake_id,'quotation_status',v_old.quotation_status,v_quotation,null,v_actor,(select p.full_name from public.profiles p where p.id=v_actor)
    );
  end if;

  update public.vehicle_intake_warehouse_status
  set stock_status = v_stock,
      missing_parts_note = v_note,
      quotation_status = v_quotation,
      updated_by = v_actor,
      updated_at = now()
  where vehicle_intake_id = p_vehicle_intake_id;
end;
$function$;

revoke all on function public.set_vehicle_intake_warehouse_status(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.set_vehicle_intake_warehouse_status(uuid,text,text,text) to authenticated;

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'vehicle_intake_warehouse_status'
    ) then
      alter publication supabase_realtime add table public.vehicle_intake_warehouse_status;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'vehicle_intake_warehouse_status_events'
    ) then
      alter publication supabase_realtime add table public.vehicle_intake_warehouse_status_events;
    end if;
  end if;
end
$publication$;

commit;
