-- Vehicle repair workflow: per-technician timers, single active vehicle lock,
-- advisor urgency/delivery/parts fields, and warehouse read-only queue.
alter table public.vehicle_intakes
  add column if not exists is_urgent boolean not null default false,
  add column if not exists expected_delivery_at timestamptz,
  add column if not exists external_parts text,
  add column if not exists closed_at timestamptz,
  add column if not exists admin_closed_at timestamptz,
  add column if not exists admin_close_reason text;

alter table public.vehicle_intake_technicians
  add column if not exists status text not null default 'assigned'
    check (status in ('assigned','in_progress','paused','completed')),
  add column if not exists pause_reason text,
  add column if not exists started_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists unassigned_at timestamptz;

create index if not exists vehicle_intake_technicians_active_tech_idx
  on public.vehicle_intake_technicians(technician_id, status)
  where unassigned_at is null;

create table if not exists public.vehicle_intake_technician_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  technician_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid not null references public.profiles(id),
  event_type text not null check (event_type in ('assigned','unassigned','started','paused','resumed','completed','admin_closed')),
  previous_status text,
  new_status text,
  reason text,
  created_at timestamptz not null default now()
);
create index if not exists vehicle_intake_technician_events_vehicle_time_idx
  on public.vehicle_intake_technician_events(vehicle_intake_id, created_at, id);
create index if not exists vehicle_intake_technician_events_tech_time_idx
  on public.vehicle_intake_technician_events(technician_id, created_at, id);

alter table public.vehicle_intake_technician_events enable row level security;
drop policy if exists "admins read vehicle intake technician events" on public.vehicle_intake_technician_events;
create policy "admins read vehicle intake technician events"
  on public.vehicle_intake_technician_events for select to authenticated
  using (public.is_admin());
drop policy if exists "technicians read own vehicle intake events" on public.vehicle_intake_technician_events;
create policy "technicians read own vehicle intake events"
  on public.vehicle_intake_technician_events for select to authenticated
  using (technician_id = (select auth.uid()));

create or replace function public.update_vehicle_intake_technician_status(
  p_vehicle_intake_id uuid,
  p_status text,
  p_pause_reason text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_old_status text;
  v_event text;
  v_now timestamptz := clock_timestamp();
begin
  if v_user is null then raise exception 'Bạn cần đăng nhập.'; end if;
  if p_status not in ('in_progress','paused','completed') then
    raise exception 'Trạng thái cập nhật không hợp lệ.';
  end if;
  if p_status = 'paused' and (nullif(btrim(p_pause_reason),'') is null or length(btrim(p_pause_reason)) > 500) then
    raise exception 'Cần nhập lý do tạm dừng, tối đa 500 ký tự.';
  end if;

  -- Serialize every start/resume request for this technician across all devices.
  perform pg_advisory_xact_lock(hashtextextended(v_user::text, 0));
  select a.status into v_old_status
  from public.vehicle_intake_technicians a
  join public.profiles p on p.id=a.technician_id
  where a.vehicle_intake_id=p_vehicle_intake_id
    and a.technician_id=v_user and a.unassigned_at is null
    and p.active=true and p.role='employee' and p.work_role='technician'
  for update of a;
  if not found then raise exception 'Không tìm thấy phân công xe hợp lệ cho tài khoản này.'; end if;

  if p_status='in_progress' then
    if v_old_status not in ('assigned','paused') then raise exception 'Xe không ở trạng thái có thể bắt đầu/tiếp tục.'; end if;
    if exists (
      select 1 from public.vehicle_intake_technicians other
      where other.technician_id=v_user and other.unassigned_at is null
        and other.status='in_progress' and other.vehicle_intake_id<>p_vehicle_intake_id
    ) then
      raise exception 'Bạn đang có một xe khác chạy thời gian. Hãy tạm dừng xe đó trước khi bắt đầu xe này.';
    end if;
    v_event := case when v_old_status='assigned' then 'started' else 'resumed' end;
    update public.vehicle_intake_technicians
      set status='in_progress', started_at=coalesce(started_at,v_now), pause_reason=null, completed_at=null
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_user;
  elsif p_status='paused' then
    if v_old_status<>'in_progress' then raise exception 'Chỉ có thể tạm dừng xe đang thực hiện.'; end if;
    v_event := 'paused';
    update public.vehicle_intake_technicians
      set status='paused', pause_reason=btrim(p_pause_reason)
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_user;
  else
    if v_old_status not in ('assigned','in_progress','paused') then raise exception 'Xe đã hoàn thành hoặc không thể cập nhật.'; end if;
    v_event := 'completed';
    update public.vehicle_intake_technicians
      set status='completed', completed_at=v_now, pause_reason=null
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_user;
  end if;

  insert into public.vehicle_intake_technician_events
    (vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status,reason,created_at)
  values (p_vehicle_intake_id,v_user,v_user,v_event,v_old_status,p_status,
    case when p_status='paused' then btrim(p_pause_reason) else null end,v_now);

  -- Close the repair intake only after every currently assigned technician is done.
  if p_status='completed' and exists (
    select 1 from public.vehicle_intake_technicians a
    where a.vehicle_intake_id=p_vehicle_intake_id and a.unassigned_at is null
  ) and not exists (
    select 1 from public.vehicle_intake_technicians a
    where a.vehicle_intake_id=p_vehicle_intake_id and a.unassigned_at is null
      and a.status<>'completed'
  ) then
    update public.vehicle_intakes
      set status='closed', closed_at=v_now
      where id=p_vehicle_intake_id and status<>'closed';
  end if;
end;
$;
revoke all on function public.update_vehicle_intake_technician_status(uuid,text,text) from public, anon;
grant execute on function public.update_vehicle_intake_technician_status(uuid,text,text) to authenticated;

create or replace function public.update_vehicle_intake_advisor_details(
  p_vehicle_intake_id uuid,
  p_is_urgent boolean,
  p_expected_delivery_at timestamptz,
  p_external_parts text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null or not exists (
    select 1 from public.profiles p where p.id=v_user and p.active=true
      and (p.role='admin' or p.work_role='intake')
  ) then raise exception 'Không có quyền cập nhật thông tin CVDV.'; end if;
  if length(coalesce(p_external_parts,''))>2000 then raise exception 'Thông tin phụ tùng tối đa 2.000 ký tự.'; end if;
  update public.vehicle_intakes
    set is_urgent=coalesce(p_is_urgent,false),
        expected_delivery_at=p_expected_delivery_at,
        external_parts=nullif(btrim(p_external_parts),'')
    where id=p_vehicle_intake_id and status<>'closed';
  if not found then raise exception 'Không tìm thấy xe hoặc hồ sơ đã đóng.'; end if;
end;
$$;
revoke all on function public.update_vehicle_intake_advisor_details(uuid,boolean,timestamptz,text) from public, anon;
grant execute on function public.update_vehicle_intake_advisor_details(uuid,boolean,timestamptz,text) to authenticated;

create or replace function public.replace_vehicle_intake_technicians(
  p_vehicle_intake_id uuid,
  p_technician_ids uuid[]
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_user uuid := auth.uid(); v_id uuid; v_old text;
begin
  if v_user is null or not exists (
    select 1 from public.profiles p where p.id=v_user and p.active=true and p.role='admin'
  ) then raise exception 'Chỉ quản lý được phân công kỹ thuật viên.'; end if;
  if exists (select 1 from unnest(coalesce(p_technician_ids,'{}'::uuid[])) x group by x having count(*)>1) then
    raise exception 'Danh sách kỹ thuật viên bị trùng.';
  end if;
  perform 1 from public.vehicle_intakes where id=p_vehicle_intake_id and status<>'closed' for update;
  if not found then raise exception 'Không tìm thấy xe hoặc hồ sơ đã đóng.'; end if;
  if exists (
    select 1 from unnest(coalesce(p_technician_ids,'{}'::uuid[])) x(id)
    left join public.profiles p on p.id=x.id
    where p.id is null or p.active is not true or p.role<>'employee' or p.work_role<>'technician'
  ) then raise exception 'Danh sách có kỹ thuật viên không hợp lệ hoặc đã khóa.'; end if;

  for v_id in
    select a.technician_id from public.vehicle_intake_technicians a
    where a.vehicle_intake_id=p_vehicle_intake_id and a.unassigned_at is null
      and not (a.technician_id=any(coalesce(p_technician_ids,'{}'::uuid[])))
    for update
  loop
    select status into v_old from public.vehicle_intake_technicians
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_id;
    update public.vehicle_intake_technicians set unassigned_at=clock_timestamp()
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_id;
    insert into public.vehicle_intake_technician_events
      (vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status,reason)
    values (p_vehicle_intake_id,v_id,v_user,'unassigned',v_old,'cancelled','Gỡ phân công bởi quản lý');
  end loop;

  foreach v_id in array coalesce(p_technician_ids,'{}'::uuid[]) loop
    if exists(select 1 from public.vehicle_intake_technicians where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_id) then
      update public.vehicle_intake_technicians
        set unassigned_at=null,status='assigned',pause_reason=null,started_at=null,completed_at=null,assigned_by=v_user
        where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_id and unassigned_at is not null;
    else
      insert into public.vehicle_intake_technicians(vehicle_intake_id,technician_id,assigned_by,status)
      values(p_vehicle_intake_id,v_id,v_user,'assigned');
    end if;
    if not exists (
      select 1 from public.vehicle_intake_technician_events e
      where e.vehicle_intake_id=p_vehicle_intake_id and e.technician_id=v_id and e.event_type='assigned'
        and e.created_at > now()-interval '1 second'
    ) then
      insert into public.vehicle_intake_technician_events
        (vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status)
      values(p_vehicle_intake_id,v_id,v_user,'assigned',null,'assigned');
    end if;
  end loop;
  update public.vehicle_intakes set status='assigned' where id=p_vehicle_intake_id and cardinality(coalesce(p_technician_ids,'{}'::uuid[]))>0;
end;
$$;
revoke all on function public.replace_vehicle_intake_technicians(uuid,uuid[]) from public, anon;
grant execute on function public.replace_vehicle_intake_technicians(uuid,uuid[]) to authenticated;

create or replace function public.admin_close_vehicle_intake(p_vehicle_intake_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user uuid:=auth.uid();
begin
  if v_user is null or not exists(select 1 from public.profiles p where p.id=v_user and p.active=true and p.role='admin') then
    raise exception 'Chỉ quản lý được đóng ngoại lệ hồ sơ.';
  end if;
  if nullif(btrim(p_reason),'') is null or length(btrim(p_reason))>500 then raise exception 'Cần nhập lý do đóng, tối đa 500 ký tự.'; end if;
  update public.vehicle_intakes set status='closed',admin_closed_at=now(),admin_close_reason=btrim(p_reason),closed_at=now()
    where id=p_vehicle_intake_id and status<>'closed';
  if not found then raise exception 'Hồ sơ không tồn tại hoặc đã đóng.'; end if;
  insert into public.vehicle_intake_technician_events(vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status,reason)
  select a.vehicle_intake_id,a.technician_id,v_user,'admin_closed',a.status,'completed',btrim(p_reason)
  from public.vehicle_intake_technicians a
  where a.vehicle_intake_id=p_vehicle_intake_id and a.unassigned_at is null and a.status<>'completed';
  update public.vehicle_intake_technicians set status='completed',completed_at=coalesce(completed_at,now()),pause_reason=null
    where vehicle_intake_id=p_vehicle_intake_id and unassigned_at is null and status<>'completed';
end;
$$;
revoke all on function public.admin_close_vehicle_intake(uuid,text) from public, anon;
grant execute on function public.admin_close_vehicle_intake(uuid,text) to authenticated;

create or replace function public.get_advisor_technician_status()
returns table(
  technician_id uuid, full_name text, availability text,
  active_vehicle_count integer, active_elapsed_seconds bigint, vehicle_summary text
)
language sql stable security definer set search_path=public
as $$
  select p.id,p.full_name,
    case when bool_or(a.status='in_progress') then 'busy'
         when bool_or(a.status='paused') then 'paused'
         when bool_or(a.status='assigned') then 'assigned' else 'free' end,
    count(a.vehicle_intake_id)::integer,
    coalesce(sum(d.seconds),0)::bigint,
    string_agg(distinct coalesce(vi.plate_number,'Chưa có biển số') || ' · ' || a.status, ', ')
  from public.profiles p
  left join public.vehicle_intake_technicians a on a.technician_id=p.id and a.unassigned_at is null and a.status<>'completed'
  left join public.vehicle_intakes vi on vi.id=a.vehicle_intake_id
  left join lateral (
    select coalesce(sum(greatest(0,extract(epoch from (coalesce(stop.created_at,now())-start.created_at)))::bigint),0) seconds
    from public.vehicle_intake_technician_events start
    left join lateral (
      select e.created_at from public.vehicle_intake_technician_events e
      where e.vehicle_intake_id=start.vehicle_intake_id and e.technician_id=start.technician_id
        and e.created_at>start.created_at and e.event_type in ('paused','completed','unassigned','admin_closed')
      order by e.created_at,e.id limit 1
    ) stop on true
    where start.vehicle_intake_id=a.vehicle_intake_id and start.technician_id=a.technician_id
      and start.event_type in ('started','resumed')
  ) d on true
  where p.active=true and p.role='employee' and p.work_role='technician'
    and exists(select 1 from public.profiles me where me.id=auth.uid() and me.active=true and (me.role='admin' or me.work_role='intake'))
  group by p.id,p.full_name
  order by p.full_name;
$$;
revoke all on function public.get_advisor_technician_status() from public, anon;
grant execute on function public.get_advisor_technician_status() to authenticated;

create or replace function public.get_parts_clerk_external_parts_requests()
returns table(plate_number text, external_parts text, advisor_name text)
language sql stable security definer set search_path=public
as $$
  select vi.plate_number,vi.external_parts,coalesce(ad.full_name,'Chưa rõ')
  from public.vehicle_intakes vi
  left join public.profiles ad on ad.id=vi.received_by
  where nullif(btrim(vi.external_parts),'') is not null and vi.status<>'closed'
    and exists(select 1 from public.profiles me where me.id=auth.uid() and me.active=true and me.work_role='parts_clerk')
  order by vi.is_urgent desc,vi.expected_delivery_at nulls last,vi.received_at;
$$;
revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

-- A KTV can have several assigned vehicles, but a partial unique index plus
-- transaction advisory lock guarantees no more than one running timer per KTV.
create unique index if not exists one_running_vehicle_per_technician
  on public.vehicle_intake_technicians(technician_id)
  where status='in_progress' and unassigned_at is null;
