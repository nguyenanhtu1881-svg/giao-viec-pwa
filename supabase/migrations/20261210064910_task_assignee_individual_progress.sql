begin;

-- Track each assignee independently while preserving the existing task status
-- as a derived summary for older clients and dashboards.
alter table public.task_assignees
  add column status text not null default 'todo',
  add column pause_reason text,
  add column started_at timestamptz,
  add column completed_at timestamptz,
  add column updated_at timestamptz not null default now();

-- Existing assignments only have the legacy shared task status. Carry that
-- value forward to each assignee instead of resetting existing work.
update public.task_assignees a
set status = t.status,
    pause_reason = case
      when t.status = 'paused' then coalesce(
        nullif(btrim(t.pause_reason), ''),
        'Lý do chưa được ghi trước khi bật tiến độ riêng.'
      )
      else null
    end,
    started_at = case
      when t.status = 'todo' then null
      else coalesce(a.started_at, t.updated_at, t.created_at)
    end,
    completed_at = case
      when t.status = 'done' then coalesce(a.completed_at, t.updated_at, t.created_at)
      else null
    end,
    updated_at = coalesce(a.updated_at, a.assigned_at, now())
from public.tasks t
where t.id = a.task_id;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.task_assignees'::regclass
      and conname = 'task_assignees_status_check'
  ) then
    alter table public.task_assignees
      add constraint task_assignees_status_check
      check (status in ('todo','doing','paused','done'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.task_assignees'::regclass
      and conname = 'task_assignees_pause_reason_check'
  ) then
    alter table public.task_assignees
      add constraint task_assignees_pause_reason_check
      check (
        (status = 'paused' and nullif(btrim(pause_reason), '') is not null)
        or (status <> 'paused' and pause_reason is null)
      );
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.task_assignees'::regclass
      and conname = 'task_assignees_completed_at_check'
  ) then
    alter table public.task_assignees
      add constraint task_assignees_completed_at_check
      check ((status = 'done') = (completed_at is not null));
  end if;
end
$$;

create index if not exists task_assignees_employee_status_idx
  on public.task_assignees (employee_id, status, task_id);

-- Keep the RLS helper callable by signed-in app users while removing anonymous
-- execution and avoiding name resolution through an exposed schema.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'admin'
      and p.active = true
  );
$function$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;

-- Client roles may create legacy assignments during a staggered PWA cache
-- update, but cannot directly change or remove individual progress.
revoke update, delete on table public.task_assignees from public, anon, authenticated;
grant select, insert on table public.task_assignees to authenticated;
revoke insert, update, delete on table public.task_status_history from public, anon, authenticated;
grant select on table public.task_status_history to authenticated;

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
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_title text := btrim(coalesce(p_title, ''));
  v_ids uuid[] := coalesce(p_employee_ids, array[]::uuid[]);
  v_distinct_count integer;
  v_task_id uuid;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'admin' and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được giao công việc.';
  end if;

  if char_length(v_title) < 1 or char_length(v_title) > 140 then
    raise exception 'Tên công việc phải có từ 1 đến 140 ký tự.';
  end if;
  if p_notes is not null and char_length(p_notes) > 1000 then
    raise exception 'Ghi chú công việc tối đa 1000 ký tự.';
  end if;
  if p_due_at is null then
    raise exception 'Cần chọn hạn hoàn thành.';
  end if;
  if p_priority not in ('normal','high') then
    raise exception 'Mức ưu tiên không hợp lệ.';
  end if;
  if cardinality(v_ids) = 0 or array_position(v_ids, null) is not null then
    raise exception 'Cần chọn ít nhất một nhân viên hợp lệ.';
  end if;

  select count(distinct supplied.employee_id)
    into v_distinct_count
  from unnest(v_ids) as supplied(employee_id);
  if v_distinct_count <> cardinality(v_ids) then
    raise exception 'Không được chọn trùng nhân viên.';
  end if;

  if exists (
    select 1
    from unnest(v_ids) as supplied(employee_id)
    left join public.profiles p on p.id = supplied.employee_id
    where p.id is null
       or p.active is not true
       or p.role is distinct from 'employee'
  ) then
    raise exception 'Chỉ được giao việc cho nhân viên đang hoạt động.';
  end if;

  insert into public.tasks (
    title, notes, status, priority, due_at, assignee_id, created_by
  ) values (
    v_title, nullif(btrim(p_notes), ''), 'todo', p_priority,
    p_due_at, v_ids[1], v_actor
  ) returning id into v_task_id;

  insert into public.task_assignees (task_id, employee_id)
  select v_task_id, supplied.employee_id
  from unnest(v_ids) as supplied(employee_id);

  return v_task_id;
end;
$function$;

create or replace function public.update_task_status(
  p_task_id uuid,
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
  v_old_status text;
  v_reason text := nullif(btrim(p_pause_reason), '');
  v_total bigint;
  v_done bigint;
  v_doing bigint;
  v_paused bigint;
  v_task_status text;
  v_task_pause_reason text;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee' and p.active = true
  ) then
    raise exception 'Tài khoản không phải nhân viên đang hoạt động.';
  end if;

  if p_status not in ('doing','paused','done') then
    raise exception 'Trạng thái công việc không hợp lệ.';
  end if;
  if p_status = 'paused' and (v_reason is null or char_length(v_reason) > 500) then
    raise exception 'Cần nhập lý do tạm dừng, tối đa 500 ký tự.';
  end if;

  -- Serialize changes for one task so its aggregate cannot become stale when
  -- multiple assignees update at the same time.
  perform 1 from public.tasks t where t.id = p_task_id for update;
  if not found then
    raise exception 'Không tìm thấy công việc.';
  end if;

  select a.status into v_old_status
  from public.task_assignees a
  where a.task_id = p_task_id and a.employee_id = v_actor
  for update;
  if not found then
    raise exception 'Bạn không được giao công việc này.';
  end if;

  if not (
    (v_old_status = 'todo' and p_status in ('doing','done'))
    or (v_old_status = 'doing' and p_status in ('paused','done'))
    or (v_old_status = 'paused' and p_status in ('doing','done'))
  ) then
    raise exception 'Không thể chuyển từ trạng thái % sang %.', v_old_status, p_status;
  end if;

  update public.task_assignees a
  set status = p_status,
      pause_reason = case when p_status = 'paused' then v_reason else null end,
      started_at = case
        when p_status = 'doing' then coalesce(a.started_at, now())
        when p_status = 'done' then coalesce(a.started_at, now())
        else a.started_at
      end,
      completed_at = case when p_status = 'done' then now() else null end,
      updated_at = now()
  where a.task_id = p_task_id and a.employee_id = v_actor;

  insert into public.task_status_history (
    task_id, changed_by, old_status, new_status, reason
  ) values (
    p_task_id, v_actor, v_old_status, p_status,
    case when p_status = 'paused' then v_reason else null end
  );

  select count(*),
         count(*) filter (where a.status = 'done'),
         count(*) filter (where a.status = 'doing'),
         count(*) filter (where a.status = 'paused'),
         string_agg(nullif(btrim(a.pause_reason), ''), E'\n')
           filter (where a.status = 'paused')
    into v_total, v_done, v_doing, v_paused, v_task_pause_reason
  from public.task_assignees a
  where a.task_id = p_task_id;

  v_task_status := case
    when v_total > 0 and v_done = v_total then 'done'
    when v_doing > 0 or v_done > 0 then 'doing'
    when v_paused > 0 then 'paused'
    else 'todo'
  end;
  if v_task_status <> 'paused' then
    v_task_pause_reason := null;
  end if;

  update public.tasks t
  set status = v_task_status,
      pause_reason = v_task_pause_reason,
      updated_at = now()
  where t.id = p_task_id;
end;
$function$;

revoke all on function public.create_task_with_assignees(text, text, timestamptz, text, uuid[]) from public, anon, authenticated;
grant execute on function public.create_task_with_assignees(text, text, timestamptz, text, uuid[]) to authenticated;

revoke all on function public.update_task_status(uuid, text, text) from public, anon, authenticated;
grant execute on function public.update_task_status(uuid, text, text) to authenticated;

commit;


