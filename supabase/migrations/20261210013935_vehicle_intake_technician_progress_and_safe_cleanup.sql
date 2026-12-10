begin;

-- Additive Phase 1 schema: no historical Production migration is rewritten.

alter table public.vehicle_intake_technicians
  add column if not exists status text not null default 'assigned',
  add column if not exists pause_reason text,
  add column if not exists started_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists unassigned_at timestamptz;

alter table public.vehicle_intakes
  add column if not exists closed_at timestamptz,
  add column if not exists admin_closed_at timestamptz,
  add column if not exists admin_closed_by uuid references public.profiles(id) on delete set null,
  add column if not exists admin_close_reason text,
  add column if not exists cleanup_claimed_at timestamptz,
  add column if not exists cleanup_claim_token uuid,
  add column if not exists cleanup_storage_removed_at timestamptz,
  add column if not exists cleanup_attempts integer not null default 0,
  add column if not exists cleanup_last_error text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intake_technicians'::regclass
      and conname = 'vehicle_intake_technicians_status_check'
  ) then
    alter table public.vehicle_intake_technicians
      add constraint vehicle_intake_technicians_status_check
      check (status in ('assigned','in_progress','paused','completed','cancelled'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intake_technicians'::regclass
      and conname = 'vehicle_intake_technicians_pause_reason_check'
  ) then
    alter table public.vehicle_intake_technicians
      add constraint vehicle_intake_technicians_pause_reason_check
      check (
        (status = 'paused' and nullif(btrim(pause_reason), '') is not null)
        or (status <> 'paused' and pause_reason is null)
      );
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intake_technicians'::regclass
      and conname = 'vehicle_intake_technicians_completed_at_check'
  ) then
    alter table public.vehicle_intake_technicians
      add constraint vehicle_intake_technicians_completed_at_check
      check ((status = 'completed') = (completed_at is not null));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intake_technicians'::regclass
      and conname = 'vehicle_intake_technicians_unassigned_at_check'
  ) then
    alter table public.vehicle_intake_technicians
      add constraint vehicle_intake_technicians_unassigned_at_check
      check ((status = 'cancelled') = (unassigned_at is not null));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intakes'::regclass
      and conname = 'vehicle_intakes_cleanup_attempts_check'
  ) then
    alter table public.vehicle_intakes
      add constraint vehicle_intakes_cleanup_attempts_check
      check (cleanup_attempts >= 0);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.vehicle_intakes'::regclass
      and conname = 'vehicle_intakes_cleanup_claim_pair_check'
  ) then
    alter table public.vehicle_intakes
      add constraint vehicle_intakes_cleanup_claim_pair_check
      check ((cleanup_claimed_at is null) = (cleanup_claim_token is null));
  end if;
end
$$;

-- Older closed records predate per-technician progress. Treat them as an
-- administrative closure so assigned technicians can still finish their work.
update public.vehicle_intakes
set admin_closed_at = coalesce(admin_closed_at, received_at),
    admin_close_reason = coalesce(
      admin_close_reason,
      'Hồ sơ đã đóng trước khi triển khai theo dõi tiến độ kỹ thuật viên.'
    ),
    closed_at = coalesce(closed_at, received_at)
where status = 'closed'
  and admin_closed_at is null;

create table if not exists public.vehicle_intake_technician_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  technician_id uuid references public.profiles(id) on delete set null,
  actor_id uuid references public.profiles(id) on delete set null,
  actor_role text not null check (actor_role in ('admin','technician','system')),
  event_type text not null check (
    event_type in ('assigned','unassigned','started','paused','resumed','completed','admin_closed')
  ),
  previous_status text,
  new_status text,
  reason text,
  created_at timestamptz not null default now(),
  constraint vehicle_intake_technician_events_reason_length_check
    check (reason is null or char_length(reason) <= 500)
);

create index if not exists vehicle_intake_technicians_active_status_idx
  on public.vehicle_intake_technicians (vehicle_intake_id, status)
  where unassigned_at is null;

create index if not exists vehicle_intake_technician_events_intake_created_idx
  on public.vehicle_intake_technician_events (vehicle_intake_id, created_at desc);

create index if not exists vehicle_intakes_cleanup_candidates_idx
  on public.vehicle_intakes (received_at)
  where status = 'closed';

-- Seed an initial audit event for assignments that existed before this migration.
insert into public.vehicle_intake_technician_events (
  vehicle_intake_id, technician_id, actor_id, actor_role,
  event_type, new_status, reason, created_at
)
select
  a.vehicle_intake_id, a.technician_id, a.assigned_by, 'admin',
  'assigned', 'assigned',
  'Phân công đã tồn tại trước khi triển khai lịch sử tiến độ.',
  a.created_at
from public.vehicle_intake_technicians a;

alter table public.vehicle_intake_technician_events enable row level security;

drop policy if exists "admins manage vehicle intake technicians" on public.vehicle_intake_technicians;
drop policy if exists "admins read vehicle intake technicians" on public.vehicle_intake_technicians;
create policy "admins read vehicle intake technicians"
  on public.vehicle_intake_technicians
  for select to authenticated
  using (public.is_admin());

drop policy if exists "technicians read own vehicle assignments" on public.vehicle_intake_technicians;
create policy "technicians read own vehicle assignments"
  on public.vehicle_intake_technicians
  for select to authenticated
  using (
    technician_id = (select auth.uid())
    and unassigned_at is null
  );

-- SECURITY DEFINER helper avoids an RLS cycle:
-- vehicle_intake_technicians policy -> vehicle_intakes policy -> assignments.
create or replace function public.is_intake_owner_of_vehicle(p_vehicle_intake_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.vehicle_intakes i
    join public.profiles p on p.id = auth.uid()
    where i.id = p_vehicle_intake_id
      and i.received_by = auth.uid()
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  );
$function$;

revoke all on function public.is_intake_owner_of_vehicle(uuid) from public, anon;
grant execute on function public.is_intake_owner_of_vehicle(uuid) to authenticated;

-- Let intake advisors see the names of technicians assigned to their own
-- vehicles, without exposing the wider employee directory.
create or replace function public.is_technician_on_intake_owned_vehicle(p_technician_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.vehicle_intakes i
    join public.vehicle_intake_technicians a on a.vehicle_intake_id = i.id
    join public.profiles advisor on advisor.id = auth.uid()
    join public.profiles technician on technician.id = a.technician_id
    where i.received_by = auth.uid()
      and a.technician_id = p_technician_id
      and a.unassigned_at is null
      and advisor.active = true
      and advisor.role = 'employee'
      and advisor.work_role = 'intake'
      and technician.work_role = 'technician'
  );
$function$;

revoke all on function public.is_technician_on_intake_owned_vehicle(uuid) from public, anon;
grant execute on function public.is_technician_on_intake_owned_vehicle(uuid) to authenticated;

drop policy if exists "intake advisors read assigned technician profiles" on public.profiles;
create policy "intake advisors read assigned technician profiles"
  on public.profiles
  for select to authenticated
  using (public.is_technician_on_intake_owned_vehicle(id));

drop policy if exists "intake advisors read assignments for own vehicles" on public.vehicle_intake_technicians;
create policy "intake advisors read assignments for own vehicles"
  on public.vehicle_intake_technicians
  for select to authenticated
  using (public.is_intake_owner_of_vehicle(vehicle_intake_id));

drop policy if exists "admins read vehicle intake technician events" on public.vehicle_intake_technician_events;
create policy "admins read vehicle intake technician events"
  on public.vehicle_intake_technician_events
  for select to authenticated
  using (public.is_admin());

drop policy if exists "technicians read own vehicle intake events" on public.vehicle_intake_technician_events;
create policy "technicians read own vehicle intake events"
  on public.vehicle_intake_technician_events
  for select to authenticated
  using (technician_id = (select auth.uid()));

grant select on public.vehicle_intake_technicians to authenticated;
grant select on public.vehicle_intake_technician_events to authenticated;
revoke insert, update, delete on public.vehicle_intake_technicians from public, anon, authenticated;
revoke insert, update, delete on public.vehicle_intake_technician_events from public, anon, authenticated;
revoke update on public.vehicle_intakes from public, anon, authenticated;

drop policy if exists "intake users read own admins and assigned technicians" on public.vehicle_intakes;
create policy "intake users read own admins and assigned technicians"
on public.vehicle_intakes
for select
to authenticated
using (
  received_by = (select auth.uid())
  or exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin' and p.active = true
  )
  or exists (
    select 1 from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = vehicle_intakes.id
      and a.technician_id = (select auth.uid())
      and a.unassigned_at is null
  )
);

drop policy if exists "intake users admins and assigned technicians read intake images" on storage.objects;
create policy "intake users admins and assigned technicians read intake images"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or exists (
      select 1 from public.profiles p
      where p.id = (select auth.uid()) and p.role = 'admin' and p.active = true
    )
    or exists (
      select 1
      from public.vehicle_intakes i
      join public.vehicle_intake_technicians a on a.vehicle_intake_id = i.id
      where i.image_path = storage.objects.name
        and a.technician_id = (select auth.uid())
        and a.unassigned_at is null
    )
  )
);

create or replace function public.replace_vehicle_intake_technicians(
  p_vehicle_intake_id uuid,
  p_technician_ids uuid[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_intake_status text;
  v_cleanup_claimed_at timestamptz;
  v_unique_count integer;
  v_active_count integer;
  v_incomplete_count integer;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'admin' and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được phân công kỹ thuật viên.';
  end if;

  if exists (
    select 1
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    where supplied.technician_id is null
  ) then
    raise exception 'Danh sách kỹ thuật viên không hợp lệ.';
  end if;

  select count(distinct supplied.technician_id)
    into v_unique_count
  from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id);

  if v_unique_count <> cardinality(coalesce(p_technician_ids, array[]::uuid[])) then
    raise exception 'Không được chọn trùng kỹ thuật viên.';
  end if;

  if exists (
    select 1
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    left join public.profiles p on p.id = supplied.technician_id
    where p.id is null
       or p.active is not true
       or p.role is distinct from 'employee'
       or p.work_role is distinct from 'technician'
  ) then
    raise exception 'Chỉ được phân công tài khoản kỹ thuật viên đang hoạt động.';
  end if;

  select i.status, i.cleanup_claimed_at
    into v_intake_status, v_cleanup_claimed_at
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
  for update;

  if not found then
    raise exception 'Không tìm thấy hồ sơ tiếp nhận xe.';
  end if;

  if v_cleanup_claimed_at is not null then
    raise exception 'Hồ sơ đang được xử lý dọn dữ liệu, không thể thay đổi phân công.';
  end if;

  if v_intake_status = 'closed' then
    raise exception 'Hồ sơ đã đóng, không thể thay đổi phân công.';
  end if;

  with prior as (
    select a.technician_id, a.status
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null
      and not (a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[])))
    for update
  ),
  changed as (
    update public.vehicle_intake_technicians a
    set status = 'cancelled',
        pause_reason = null,
        completed_at = null,
        unassigned_at = now(),
        updated_at = now()
    from prior p
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.technician_id = p.technician_id
    returning a.technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, previous_status, new_status, reason
  )
  select p_vehicle_intake_id, p.technician_id, v_actor, 'admin',
         'unassigned', p.status, 'cancelled', 'Admin đã gỡ phân công.'
  from prior p
  join changed c using (technician_id);

  with changed as (
    update public.vehicle_intake_technicians a
    set status = 'assigned',
        pause_reason = null,
        started_at = null,
        completed_at = null,
        unassigned_at = null,
        assigned_by = v_actor,
        updated_at = now()
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[]))
      and a.unassigned_at is not null
    returning a.technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, previous_status, new_status, reason
  )
  select p_vehicle_intake_id, c.technician_id, v_actor, 'admin',
         'assigned', 'cancelled', 'assigned', 'Admin phân công lại.'
  from changed c;

  with added as (
    insert into public.vehicle_intake_technicians (
      vehicle_intake_id, technician_id, assigned_by
    )
    select p_vehicle_intake_id, supplied.technician_id, v_actor
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    where not exists (
      select 1 from public.vehicle_intake_technicians existing
      where existing.vehicle_intake_id = p_vehicle_intake_id
        and existing.technician_id = supplied.technician_id
    )
    on conflict (vehicle_intake_id, technician_id) do nothing
    returning technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, new_status, reason
  )
  select p_vehicle_intake_id, a.technician_id, v_actor, 'admin',
         'assigned', 'assigned', 'Admin phân công kỹ thuật viên.'
  from added a;

  select count(*), count(*) filter (where a.status <> 'completed')
    into v_active_count, v_incomplete_count
  from public.vehicle_intake_technicians a
  where a.vehicle_intake_id = p_vehicle_intake_id
    and a.unassigned_at is null;

  update public.vehicle_intakes i
  set status = case
        when v_active_count = 0 then 'new'
        when v_incomplete_count = 0 then 'closed'
        else 'assigned'
      end,
      closed_at = case
        when v_active_count > 0 and v_incomplete_count = 0 then coalesce(i.closed_at, now())
        else null
      end
  where i.id = p_vehicle_intake_id;
end;
$function$;

create or replace function public.update_vehicle_intake_technician_status(
  p_vehicle_intake_id uuid,
  p_status text,
  p_pause_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_intake_status text;
  v_admin_closed_at timestamptz;
  v_cleanup_claimed_at timestamptz;
  v_current_status text;
  v_active_count integer;
  v_incomplete_count integer;
  v_event_type text;
  v_reason text := nullif(btrim(p_pause_reason), '');
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'technician'
  ) then
    raise exception 'Tài khoản không phải kỹ thuật viên đang hoạt động.';
  end if;

  if p_status not in ('in_progress','paused','completed') then
    raise exception 'Trạng thái kỹ thuật viên không hợp lệ.';
  end if;

  if p_status = 'paused' and (v_reason is null or char_length(v_reason) > 500) then
    raise exception 'Cần nhập lý do tạm dừng, tối đa 500 ký tự.';
  end if;

  select i.status, i.admin_closed_at, i.cleanup_claimed_at
    into v_intake_status, v_admin_closed_at, v_cleanup_claimed_at
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
  for update;

  if not found then
    raise exception 'Không tìm thấy hồ sơ tiếp nhận xe.';
  end if;

  if v_cleanup_claimed_at is not null then
    raise exception 'Hồ sơ đang được xử lý dọn dữ liệu.';
  end if;

  select a.status
    into v_current_status
  from public.vehicle_intake_technicians a
  where a.vehicle_intake_id = p_vehicle_intake_id
    and a.technician_id = v_actor
    and a.unassigned_at is null
  for update;

  if not found then
    raise exception 'Bạn không được phân công hồ sơ xe này.';
  end if;

  if v_current_status in ('completed','cancelled') then
    raise exception 'Phân công này đã kết thúc.';
  end if;

  if v_intake_status = 'closed' and v_admin_closed_at is null then
    raise exception 'Xe đã tự đóng sau khi tất cả kỹ thuật viên hoàn thành.';
  end if;

  if v_admin_closed_at is not null and p_status <> 'completed' then
    raise exception 'Hồ sơ đã được Admin đóng ngoại lệ; chỉ có thể xác nhận hoàn thành.';
  end if;

  if v_admin_closed_at is not null then
    if p_status <> 'completed' or v_current_status not in ('assigned','in_progress','paused') then
      raise exception 'Hồ sơ đã được Admin đóng ngoại lệ; chỉ phân công chưa hoàn thành mới được xác nhận hoàn thành.';
    end if;
  elsif not (
    (v_current_status = 'assigned' and p_status = 'in_progress')
    or (v_current_status = 'in_progress' and p_status in ('paused','completed'))
    or (v_current_status = 'paused' and p_status in ('in_progress','completed'))
  ) then
    raise exception 'Không thể chuyển từ trạng thái % sang %.', v_current_status, p_status;
  end if;

  update public.vehicle_intake_technicians a
  set status = p_status,
      pause_reason = case when p_status = 'paused' then v_reason else null end,
      started_at = coalesce(a.started_at, now()),
      completed_at = case when p_status = 'completed' then now() else null end,
      updated_at = now()
  where a.vehicle_intake_id = p_vehicle_intake_id
    and a.technician_id = v_actor
    and a.unassigned_at is null;

  v_event_type := case
    when p_status = 'in_progress' and v_current_status = 'paused' then 'resumed'
    when p_status = 'in_progress' then 'started'
    when p_status = 'paused' then 'paused'
    else 'completed'
  end;

  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, previous_status, new_status, reason
  )
  values (
    p_vehicle_intake_id, v_actor, v_actor, 'technician',
    v_event_type, v_current_status, p_status,
    case when p_status = 'paused' then v_reason else null end
  );

  if v_admin_closed_at is null then
    select count(*), count(*) filter (where a.status <> 'completed')
      into v_active_count, v_incomplete_count
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null;

    update public.vehicle_intakes i
    set status = case
          when v_active_count > 0 and v_incomplete_count = 0 then 'closed'
          when v_active_count > 0 then 'assigned'
          else 'new'
        end,
        closed_at = case
          when v_active_count > 0 and v_incomplete_count = 0 then coalesce(i.closed_at, now())
          else null
        end
    where i.id = p_vehicle_intake_id;
  end if;
end;
$function$;

create or replace function public.admin_close_vehicle_intake(
  p_vehicle_intake_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_current_status text;
  v_cleanup_claimed_at timestamptz;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'admin' and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được đóng hồ sơ ngoại lệ.';
  end if;

  if nullif(btrim(p_reason), '') is null or char_length(btrim(p_reason)) > 500 then
    raise exception 'Cần nhập lý do đóng hồ sơ, tối đa 500 ký tự.';
  end if;

  select i.status, i.cleanup_claimed_at
    into v_current_status, v_cleanup_claimed_at
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
  for update;

  if not found then
    raise exception 'Không tìm thấy hồ sơ tiếp nhận xe.';
  end if;

  if v_cleanup_claimed_at is not null then
    raise exception 'Hồ sơ đang được xử lý dọn dữ liệu.';
  end if;

  if v_current_status = 'closed' then
    raise exception 'Hồ sơ đã đóng.';
  end if;

  update public.vehicle_intakes i
  set status = 'closed',
      closed_at = now(),
      admin_closed_at = now(),
      admin_closed_by = v_actor,
      admin_close_reason = btrim(p_reason)
  where i.id = p_vehicle_intake_id;

  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, actor_id, actor_role, event_type,
    previous_status, new_status, reason
  )
  values (
    p_vehicle_intake_id, v_actor, 'admin', 'admin_closed',
    v_current_status, 'closed', btrim(p_reason)
  );
end;
$function$;

create or replace function public.claim_expired_vehicle_intakes(
  p_cutoff timestamptz,
  p_limit integer default 100
)
returns table (
  vehicle_intake_id uuid,
  image_path text,
  claim_token uuid,
  storage_removed_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_cutoff is null then
    raise exception 'Thời điểm giới hạn dọn dữ liệu không hợp lệ.';
  end if;

  return query
  with candidates as (
    select i.id
    from public.vehicle_intakes i
    where i.status = 'closed'
      and i.closed_at is not null
      and i.closed_at <= p_cutoff
      and (
        i.cleanup_claimed_at is null
        or i.cleanup_claimed_at < now() - interval '30 minutes'
      )
      and exists (
        select 1 from public.vehicle_intake_technicians a
        where a.vehicle_intake_id = i.id
          and a.unassigned_at is null
      )
      and not exists (
        select 1 from public.vehicle_intake_technicians a
        where a.vehicle_intake_id = i.id
          and a.unassigned_at is null
          and a.status <> 'completed'
      )
    order by i.closed_at asc
    limit greatest(1, least(coalesce(p_limit, 100), 100))
    for update skip locked
  ),
  claimed as (
    update public.vehicle_intakes i
    set cleanup_claimed_at = now(),
        cleanup_claim_token = gen_random_uuid(),
        cleanup_attempts = i.cleanup_attempts + 1,
        cleanup_last_error = null
    from candidates c
    where i.id = c.id
    returning i.id, i.image_path, i.cleanup_claim_token, i.cleanup_storage_removed_at
  )
  select c.id, c.image_path, c.cleanup_claim_token, c.cleanup_storage_removed_at
  from claimed c;
end;
$function$;

create or replace function public.mark_vehicle_intake_storage_removed(
  p_vehicle_intake_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.vehicle_intakes i
  set cleanup_storage_removed_at = coalesce(i.cleanup_storage_removed_at, now()),
      cleanup_last_error = null
  where i.id = p_vehicle_intake_id
    and i.cleanup_claim_token = p_claim_token
    and i.cleanup_claimed_at is not null;

  if not found then
    raise exception 'Không tìm thấy quyền nhận giữ hồ sơ dọn dữ liệu.';
  end if;
end;
$function$;

create or replace function public.release_vehicle_intake_cleanup_claim(
  p_vehicle_intake_id uuid,
  p_claim_token uuid,
  p_error text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.vehicle_intakes i
  set cleanup_claimed_at = null,
      cleanup_claim_token = null,
      cleanup_last_error = left(coalesce(nullif(btrim(p_error), ''), 'Lỗi dọn dữ liệu không xác định.'), 500)
  where i.id = p_vehicle_intake_id
    and i.cleanup_claim_token = p_claim_token
    and i.cleanup_claimed_at is not null;

  return found;
end;
$function$;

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
    and i.closed_at <= now() - interval '45 days'
    and i.cleanup_storage_removed_at is not null
    and not exists (
      select 1 from public.vehicle_intake_technicians a
      where a.vehicle_intake_id = i.id
        and a.unassigned_at is null
        and a.status <> 'completed'
    );

  if not found then
    raise exception 'Không thể hoàn tất xóa hồ sơ: chưa xác nhận xóa ảnh hoặc quyền nhận giữ đã hết hiệu lực.';
  end if;
end;
$function$;

revoke all on function public.replace_vehicle_intake_technicians(uuid, uuid[]) from public, anon, authenticated;
grant execute on function public.replace_vehicle_intake_technicians(uuid, uuid[]) to authenticated;

revoke all on function public.update_vehicle_intake_technician_status(uuid, text, text) from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_technician_status(uuid, text, text) to authenticated;

revoke all on function public.admin_close_vehicle_intake(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_close_vehicle_intake(uuid, text) to authenticated;

revoke all on function public.claim_expired_vehicle_intakes(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.claim_expired_vehicle_intakes(timestamptz, integer) to service_role;

revoke all on function public.mark_vehicle_intake_storage_removed(uuid, uuid) from public, anon, authenticated;
grant execute on function public.mark_vehicle_intake_storage_removed(uuid, uuid) to service_role;

revoke all on function public.release_vehicle_intake_cleanup_claim(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.release_vehicle_intake_cleanup_claim(uuid, uuid, text) to service_role;

revoke all on function public.finalize_vehicle_intake_cleanup(uuid, uuid) from public, anon, authenticated;
grant execute on function public.finalize_vehicle_intake_cleanup(uuid, uuid) to service_role;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'vehicle_intake_technicians'
    ) then
      alter publication supabase_realtime add table public.vehicle_intake_technicians;
    end if;

    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'vehicle_intakes'
    ) then
      alter publication supabase_realtime add table public.vehicle_intakes;
    end if;

    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'vehicle_intake_technician_events'
    ) then
      alter publication supabase_realtime add table public.vehicle_intake_technician_events;
    end if;

    -- The task board listens for status changes on the parent tasks table.
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'tasks'
    ) then
      alter publication supabase_realtime add table public.tasks;
    end if;
  end if;
end
$$;

commit;


-- Refresh the scheduled request with Authorization as well as apikey.
-- Edge Functions verify JWT by default; the anon JWT is public and the
-- separate Vault token remains the authorization secret for this job.
do $schedule$
declare
  v_job_id bigint;
begin
  select jobid into v_job_id
  from cron.job
  where jobname = 'vehicle-intakes-retention'
  limit 1;

  if v_job_id is not null then
    perform cron.unschedule(v_job_id);
  end if;

  perform cron.schedule(
    'vehicle-intakes-retention',
    '30 19 * * *',
    $job$
      select net.http_post(
        url := 'https://xpxmxszuoiagvbmpuboc.supabase.co/functions/v1/cleanup-vehicle-intakes',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'apikey', 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1Y29jIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NDY0NTcsImV4cCI6MjEwNzQyMjQ1N30.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1Y29jIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NDY0NTcsImV4cCI6MjEwNzQyMjQ1N30.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA',
          'x-intake-cleanup-token', (select decrypted_secret from vault.decrypted_secrets where name = 'vehicle_intake_cleanup_token')
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 120000
      );
    $job$
  );
end
$schedule$;


-- Match the retention lookup order to the actual closure timestamp.
create index if not exists vehicle_intakes_cleanup_closed_at_idx
  on public.vehicle_intakes (closed_at)
  where status = 'closed' and closed_at is not null;
