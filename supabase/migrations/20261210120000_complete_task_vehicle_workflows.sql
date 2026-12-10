-- Complete task and vehicle-intake workflows used by app.js.
-- This migration is intentionally additive. It does not delete or rewrite existing records.

-- ---------------------------------------------------------------------------
-- 1. Per-employee task progress (instead of sharing one status on tasks).
-- ---------------------------------------------------------------------------
alter table public.task_assignees
  add column if not exists status text not null default 'todo',
  add column if not exists pause_reason text,
  add column if not exists started_at timestamptz,
  add column if not exists completed_at timestamptz;

alter table public.task_assignees
  drop constraint if exists task_assignees_status_check;
alter table public.task_assignees
  add constraint task_assignees_status_check
  check (status in ('todo','doing','paused','done'));

-- Keep existing assignments consistent with their legacy parent task status.
update public.task_assignees a
set status = case when t.status in ('todo','doing','paused','done') then t.status else 'todo' end,
    pause_reason = case when t.status = 'paused' then t.pause_reason else null end,
    started_at = case when t.status in ('doing','paused','done') then coalesce(a.started_at,t.updated_at) else a.started_at end,
    completed_at = case when t.status = 'done' then coalesce(a.completed_at,t.updated_at) else a.completed_at end
from public.tasks t
where t.id = a.task_id
  and a.status = 'todo'
  and t.status <> 'todo';

create or replace function public.create_task_with_assignees(
  p_title text,
  p_notes text,
  p_due_at timestamptz,
  p_priority text,
  p_employee_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_task_id uuid;
  v_employee_count integer;
  v_primary uuid;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'Chỉ quản lý mới được giao công việc.';
  end if;
  if nullif(btrim(p_title),'') is null or char_length(btrim(p_title)) > 140 then
    raise exception 'Tên công việc phải có từ 1 đến 140 ký tự.';
  end if;
  if p_due_at is null then raise exception 'Vui lòng chọn hạn hoàn thành.'; end if;
  if p_priority not in ('normal','high') then raise exception 'Mức ưu tiên không hợp lệ.'; end if;
  if p_employee_ids is null or cardinality(p_employee_ids)=0 then
    raise exception 'Vui lòng chọn ít nhất một nhân viên.';
  end if;
  select count(distinct e.employee_id), min(e.employee_id::text)::uuid
    into v_employee_count, v_primary
  from unnest(p_employee_ids) as e(employee_id);
  if v_employee_count <> cardinality(p_employee_ids) then
    raise exception 'Danh sách nhân viên bị trùng.';
  end if;
  if exists (
    select 1 from unnest(p_employee_ids) as e(employee_id)
    left join public.profiles p on p.id=e.employee_id
    where p.id is null or p.active is not true or p.role <> 'employee'
  ) then
    raise exception 'Danh sách có tài khoản không hoạt động hoặc không phải nhân viên.';
  end if;

  insert into public.tasks(title,notes,due_at,priority,assignee_id,created_by,status,updated_at)
  values(btrim(p_title),nullif(btrim(p_notes),''),p_due_at,p_priority,v_primary,auth.uid(),'todo',now())
  returning id into v_task_id;

  insert into public.task_assignees(task_id,employee_id,status)
  select v_task_id,e.employee_id,'todo' from unnest(p_employee_ids) as e(employee_id);

  return v_task_id;
end;
$$;
revoke all on function public.create_task_with_assignees(text,text,timestamptz,text,uuid[]) from public, anon;
grant execute on function public.create_task_with_assignees(text,text,timestamptz,text,uuid[]) to authenticated;

create or replace function public.update_task_status(
  p_task_id uuid,
  p_status text,
  p_pause_reason text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old_status text;
  v_parent_status text;
  v_actor uuid := auth.uid();
begin
  if v_actor is null then raise exception 'Bạn cần đăng nhập.'; end if;
  if p_status not in ('todo','doing','paused','done') then raise exception 'Trạng thái không hợp lệ.'; end if;
  if p_status='paused' and nullif(btrim(p_pause_reason),'') is null then
    raise exception 'Vui lòng nhập lý do tạm dừng.';
  end if;

  select a.status into v_old_status
  from public.task_assignees a
  where a.task_id=p_task_id and a.employee_id=v_actor
  limit 1
  for update;
  if not found then
    -- Legacy single-assignee rows are kept operable until their assignments are normalized.
    if exists(select 1 from public.tasks t where t.id=p_task_id and t.assignee_id=v_actor)
       and not exists(select 1 from public.task_assignees a where a.task_id=p_task_id and a.employee_id=v_actor) then
      insert into public.task_assignees(task_id,employee_id,status)
      values(p_task_id,v_actor,'todo') on conflict do nothing;
      select status into v_old_status from public.task_assignees where task_id=p_task_id and employee_id=v_actor for update;
    else
      raise exception 'Bạn không có quyền cập nhật công việc này.';
    end if;
  end if;

  update public.task_assignees
  set status=p_status,
      pause_reason=case when p_status='paused' then btrim(p_pause_reason) else null end,
      started_at=case when p_status in ('doing','paused','done') then coalesce(started_at,now()) else started_at end,
      completed_at=case when p_status='done' then now() else null end
  where task_id=p_task_id and employee_id=v_actor;

  if not found then raise exception 'Không tìm thấy phân công của bạn.'; end if;

  insert into public.task_status_history(task_id,changed_by,old_status,new_status,reason)
  values(p_task_id,v_actor,v_old_status,p_status,case when p_status='paused' then btrim(p_pause_reason) else null end);

  select case
    when bool_and(status='done') then 'done'
    when bool_or(status='doing') then 'doing'
    when bool_or(status='paused') then 'paused'
    else 'todo'
  end
  into v_parent_status
  from public.task_assignees
  where task_id=p_task_id;

  update public.tasks
  set status=coalesce(v_parent_status,'todo'),
      pause_reason=case when v_parent_status='paused' then
        (select string_agg(distinct pause_reason,'; ') from public.task_assignees where task_id=p_task_id and status='paused')
        else null end,
      updated_at=now()
  where id=p_task_id;
end;
$$;
revoke all on function public.update_task_status(uuid,text,text) from public, anon;
grant execute on function public.update_task_status(uuid,text,text) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Vehicle intake assignment progress, audit events and close timestamps.
-- ---------------------------------------------------------------------------
alter table public.vehicle_intakes
  add column if not exists closed_at timestamptz,
  add column if not exists admin_closed_at timestamptz,
  add column if not exists admin_close_reason text,
  add column if not exists cleanup_claim_token uuid,
  add column if not exists cleanup_claimed_at timestamptz,
  add column if not exists storage_removed_at timestamptz,
  add column if not exists cleanup_last_error text;

alter table public.vehicle_intake_technicians
  add column if not exists status text not null default 'assigned',
  add column if not exists pause_reason text,
  add column if not exists started_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists unassigned_at timestamptz;

alter table public.vehicle_intake_technicians
  drop constraint if exists vehicle_intake_technicians_status_check;
alter table public.vehicle_intake_technicians
  add constraint vehicle_intake_technicians_status_check
  check (status in ('assigned','in_progress','paused','completed'));

create table if not exists public.vehicle_intake_technician_events (
  id bigint generated always as identity primary key,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  technician_id uuid references public.profiles(id) on delete set null,
  actor_id uuid references public.profiles(id) on delete set null,
  event_type text not null check (event_type in ('assigned','unassigned','started','paused','resumed','completed','admin_closed')),
  previous_status text,
  new_status text,
  reason text,
  created_at timestamptz not null default now()
);
create index if not exists vehicle_intake_technician_events_intake_created_idx
  on public.vehicle_intake_technician_events(vehicle_intake_id,created_at desc);
alter table public.vehicle_intake_technician_events enable row level security;
drop policy if exists "admins and assigned technicians read vehicle intake events" on public.vehicle_intake_technician_events;
create policy "admins and assigned technicians read vehicle intake events"
on public.vehicle_intake_technician_events for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.vehicle_intake_technicians a
    where a.vehicle_intake_id=vehicle_intake_technician_events.vehicle_intake_id
      and a.technician_id=(select auth.uid())
  )
);
grant select on public.vehicle_intake_technician_events to authenticated;

create index if not exists vehicle_intakes_closed_at_idx
  on public.vehicle_intakes(closed_at)
  where status='closed';

create or replace function public.replace_vehicle_intake_technicians(
  p_vehicle_intake_id uuid,
  p_technician_ids uuid[]
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_old_status text;
  v_new_id uuid;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'Chỉ quản lý mới được phân công kỹ thuật viên.';
  end if;
  if not exists(select 1 from public.vehicle_intakes where id=p_vehicle_intake_id and status<>'closed' for update) then
    raise exception 'Không tìm thấy hồ sơ hoặc hồ sơ đã đóng.';
  end if;
  if coalesce(cardinality(p_technician_ids),0) <> (
    select count(distinct e.technician_id) from unnest(coalesce(p_technician_ids,'{}'::uuid[])) as e(technician_id)
  ) then raise exception 'Danh sách kỹ thuật viên bị trùng.'; end if;
  if exists (
    select 1 from unnest(coalesce(p_technician_ids,'{}'::uuid[])) as e(technician_id)
    left join public.profiles p on p.id=e.technician_id
    where p.id is null or p.active is not true or p.role<>'employee' or p.work_role<>'technician'
  ) then raise exception 'Chỉ được phân công kỹ thuật viên đang hoạt động.'; end if;

  for v_id,v_old_status in
    select technician_id,status from public.vehicle_intake_technicians
    where vehicle_intake_id=p_vehicle_intake_id and unassigned_at is null
      and not (technician_id=any(coalesce(p_technician_ids,'{}'::uuid[])))
  loop
    update public.vehicle_intake_technicians
      set unassigned_at=now()
      where vehicle_intake_id=p_vehicle_intake_id and technician_id=v_id and unassigned_at is null;
    insert into public.vehicle_intake_technician_events(vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status)
      values(p_vehicle_intake_id,v_id,auth.uid(),'unassigned',v_old_status,null);
  end loop;

  foreach v_new_id in array coalesce(p_technician_ids,'{}'::uuid[]) loop
    insert into public.vehicle_intake_technicians(vehicle_intake_id,technician_id,assigned_by,status,unassigned_at)
    values(p_vehicle_intake_id,v_new_id,auth.uid(),'assigned',null)
    on conflict(vehicle_intake_id,technician_id) do update
      set assigned_by=excluded.assigned_by,status='assigned',pause_reason=null,
          started_at=null,completed_at=null,unassigned_at=null,created_at=now();
    insert into public.vehicle_intake_technician_events(vehicle_intake_id,technician_id,actor_id,event_type,new_status)
      values(p_vehicle_intake_id,v_new_id,auth.uid(),'assigned','assigned');
  end loop;

  update public.vehicle_intakes
  set status=case when coalesce(cardinality(p_technician_ids),0)>0 then 'assigned' else 'new' end,
      closed_at=null,admin_closed_at=null,admin_close_reason=null
  where id=p_vehicle_intake_id;
end;
$$;
revoke all on function public.replace_vehicle_intake_technicians(uuid,uuid[]) from public,anon;
grant execute on function public.replace_vehicle_intake_technicians(uuid,uuid[]) to authenticated;

create or replace function public.update_vehicle_intake_technician_status(
  p_vehicle_intake_id uuid,
  p_status text,
  p_pause_reason text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old_status text;
  v_event text;
begin
  if auth.uid() is null then raise exception 'Bạn cần đăng nhập.'; end if;
  if p_status not in ('in_progress','paused','completed') then raise exception 'Trạng thái không hợp lệ.'; end if;
  if p_status='paused' and nullif(btrim(p_pause_reason),'') is null then
    raise exception 'Vui lòng nhập lý do tạm dừng.';
  end if;

  select status into v_old_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id=p_vehicle_intake_id and technician_id=auth.uid() and unassigned_at is null
  for update;
  if not found then raise exception 'Bạn không được phân công xe này.'; end if;
  if v_old_status='completed' then raise exception 'Công việc này đã hoàn thành.'; end if;
  if (v_old_status='assigned' and p_status not in ('in_progress','completed'))
    or (v_old_status='in_progress' and p_status not in ('paused','completed'))
    or (v_old_status='paused' and p_status not in ('in_progress','completed')) then
    raise exception 'Không thể chuyển từ trạng thái hiện tại sang trạng thái này.';
  end if;

  update public.vehicle_intake_technicians
  set status=p_status,
      pause_reason=case when p_status='paused' then btrim(p_pause_reason) else null end,
      started_at=case when p_status in ('in_progress','paused','completed') then coalesce(started_at,now()) else started_at end,
      completed_at=case when p_status='completed' then now() else null end
  where vehicle_intake_id=p_vehicle_intake_id and technician_id=auth.uid() and unassigned_at is null;

  v_event:=case when p_status='in_progress' and v_old_status='paused' then 'resumed'
                when p_status='in_progress' then 'started'
                when p_status='paused' then 'paused' else 'completed' end;
  insert into public.vehicle_intake_technician_events(vehicle_intake_id,technician_id,actor_id,event_type,previous_status,new_status,reason)
  values(p_vehicle_intake_id,auth.uid(),auth.uid(),v_event,v_old_status,p_status,case when p_status='paused' then btrim(p_pause_reason) else null end);

  if not exists (
    select 1 from public.vehicle_intake_technicians
    where vehicle_intake_id=p_vehicle_intake_id and unassigned_at is null and status<>'completed'
  ) and exists (
    select 1 from public.vehicle_intake_technicians
    where vehicle_intake_id=p_vehicle_intake_id and unassigned_at is null
  ) then
    update public.vehicle_intakes
    set status='closed',closed_at=coalesce(closed_at,now())
    where id=p_vehicle_intake_id and admin_closed_at is null;
  end if;
end;
$$;
revoke all on function public.update_vehicle_intake_technician_status(uuid,text,text) from public,anon;
grant execute on function public.update_vehicle_intake_technician_status(uuid,text,text) to authenticated;

create or replace function public.admin_close_vehicle_intake(
  p_vehicle_intake_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'Chỉ quản lý mới được đóng ngoại lệ hồ sơ.';
  end if;
  if nullif(btrim(p_reason),'') is null then raise exception 'Vui lòng nhập lý do đóng hồ sơ.'; end if;
  update public.vehicle_intakes
  set status='closed',closed_at=now(),admin_closed_at=now(),admin_close_reason=btrim(p_reason)
  where id=p_vehicle_intake_id and status<>'closed';
  if not found then raise exception 'Không tìm thấy hồ sơ hoặc hồ sơ đã đóng.'; end if;
  insert into public.vehicle_intake_technician_events(vehicle_intake_id,actor_id,event_type,reason)
  values(p_vehicle_intake_id,auth.uid(),'admin_closed',btrim(p_reason));
end;
$$;
revoke all on function public.admin_close_vehicle_intake(uuid,text) from public,anon;
grant execute on function public.admin_close_vehicle_intake(uuid,text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Claim-based 45-day cleanup. Only closed vehicles are eligible.
--    A record is deleted only after its private Storage image was removed.
-- ---------------------------------------------------------------------------
create or replace function public.claim_expired_vehicle_intakes(
  p_cutoff timestamptz,
  p_limit integer default 100
)
returns table(vehicle_intake_id uuid,image_path text,claim_token uuid,storage_removed_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'Service role required.'; end if;
  return query
  with eligible as (
    select i.id
    from public.vehicle_intakes i
    where i.status='closed'
      and i.closed_at is not null
      and i.closed_at<=p_cutoff
      and (i.cleanup_claimed_at is null or i.cleanup_claimed_at < now()-interval '30 minutes')
      and (
        i.admin_closed_at is not null
        or not exists (
          select 1 from public.vehicle_intake_technicians a
          where a.vehicle_intake_id=i.id and a.unassigned_at is null and a.status<>'completed'
        )
      )
    order by i.closed_at asc
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,100),500))
  )
  update public.vehicle_intakes i
  set cleanup_claim_token=gen_random_uuid(),cleanup_claimed_at=now(),cleanup_last_error=null
  from eligible e
  where i.id=e.id
  returning i.id,i.image_path,i.cleanup_claim_token,i.storage_removed_at;
end;
$$;
revoke all on function public.claim_expired_vehicle_intakes(timestamptz,integer) from public,anon,authenticated;
grant execute on function public.claim_expired_vehicle_intakes(timestamptz,integer) to service_role;

create or replace function public.mark_vehicle_intake_storage_removed(
  p_vehicle_intake_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'Service role required.'; end if;
  update public.vehicle_intakes
  set storage_removed_at=coalesce(storage_removed_at,now())
  where id=p_vehicle_intake_id and cleanup_claim_token=p_claim_token;
  if not found then raise exception 'Cleanup claim is no longer valid.'; end if;
end;
$$;
revoke all on function public.mark_vehicle_intake_storage_removed(uuid,uuid) from public,anon,authenticated;
grant execute on function public.mark_vehicle_intake_storage_removed(uuid,uuid) to service_role;

create or replace function public.finalize_vehicle_intake_cleanup(
  p_vehicle_intake_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'Service role required.'; end if;
  delete from public.vehicle_intakes
  where id=p_vehicle_intake_id
    and status='closed'
    and closed_at is not null
    and closed_at<=now()-interval '45 days'
    and cleanup_claim_token=p_claim_token
    and storage_removed_at is not null
    and (
      vehicle_intakes.admin_closed_at is not null
      or not exists (
        select 1 from public.vehicle_intake_technicians a
        where a.vehicle_intake_id=p_vehicle_intake_id and a.unassigned_at is null and a.status<>'completed'
      )
    );
  if not found then raise exception 'Record is not eligible for final cleanup.'; end if;
end;
$$;
revoke all on function public.finalize_vehicle_intake_cleanup(uuid,uuid) from public,anon,authenticated;
grant execute on function public.finalize_vehicle_intake_cleanup(uuid,uuid) to service_role;

create or replace function public.release_vehicle_intake_cleanup_claim(
  p_vehicle_intake_id uuid,
  p_claim_token uuid,
  p_error text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'Service role required.'; end if;
  update public.vehicle_intakes
  set cleanup_claim_token=null,cleanup_claimed_at=null,cleanup_last_error=left(coalesce(p_error,'Cleanup failed'),1000)
  where id=p_vehicle_intake_id and cleanup_claim_token=p_claim_token;
end;
$$;
revoke all on function public.release_vehicle_intake_cleanup_claim(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.release_vehicle_intake_cleanup_claim(uuid,uuid,text) to service_role;

-- Enable realtime for the audit events used by the advisor/admin screens.
do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
    and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vehicle_intake_technician_events') then
    alter publication supabase_realtime add table public.vehicle_intake_technician_events;
  end if;
end $$;


-- The existing scheduled request supplied only apikey. Include Authorization too,
-- so Edge Functions with JWT verification enabled accept the scheduled request.
do $schedule$
declare
  v_job_id bigint;
begin
  select jobid into v_job_id
  from cron.job
  where jobname='vehicle-intakes-retention'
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
          'apikey', 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1Ym9jIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NDY0NTcsImV4cCI6MjEwNzQyMjQ1N30.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1Ym9jIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NDY0NTcsImV4cCI6MjEwNzQyMjQ1N30.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA',
          'x-intake-cleanup-token', (select decrypted_secret from vault.decrypted_secrets where name='vehicle_intake_cleanup_token')
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 120000
      );
    $job$
  );
end
$schedule$;
