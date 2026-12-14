-- Track each assignee's progress independently while retaining tasks.status
-- as a compatibility/summary field for existing dashboards and integrations.

alter table public.task_assignees
  add column if not exists status text not null default 'todo'
    check (status in ('todo','doing','paused','done')),
  add column if not exists pause_reason text,
  add column if not exists started_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

-- Preserve the existing task-level status for every already-assigned employee.
update public.task_assignees a
set status = t.status,
    pause_reason = case when t.status = 'paused' then t.pause_reason else null end,
    started_at = case when t.status in ('doing','paused','done') then t.updated_at else null end,
    completed_at = case when t.status = 'done' then t.updated_at else null end,
    updated_at = coalesce(t.updated_at, now())
from public.tasks t
where t.id = a.task_id;

create index if not exists task_assignees_employee_status_idx
  on public.task_assignees (employee_id, status);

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
  v_task_old_status text;
  v_reason text := nullif(btrim(p_pause_reason), '');
  v_is_admin boolean;
  v_assignee_count integer;
  v_done_count integer;
  v_doing_count integer;
  v_paused_count integer;
  v_summary_status text;
begin
  if v_actor is null then
    raise exception 'Bạn cần đăng nhập.';
  end if;

  select (p.role = 'admin' and p.active = true)
    into v_is_admin
  from public.profiles p
  where p.id = v_actor and p.active = true;

  if not found then
    raise exception 'Tài khoản không hoạt động.';
  end if;

  if p_status not in ('todo','doing','paused','done') then
    raise exception 'Trạng thái không hợp lệ.';
  end if;

  if p_status = 'paused' and (v_reason is null or char_length(v_reason) > 500) then
    raise exception 'Vui lòng nhập lý do tạm dừng, tối đa 500 ký tự.';
  end if;

  -- Serialize status changes for this task so concurrent assignees cannot
  -- overwrite the task-level summary using stale snapshots.
  select t.status into v_task_old_status
  from public.tasks t
  where t.id = p_task_id
  for update;

  if not found then
    raise exception 'Không tìm thấy công việc.';
  end if;

  if coalesce(v_is_admin,false) then
    -- Admin action is an explicit task-wide override.
    select count(*) into v_assignee_count
    from public.task_assignees a
    where a.task_id = p_task_id;
    if v_assignee_count = 0 then
      raise exception 'Công việc chưa có người được phân công.';
    end if;

    update public.task_assignees a
    set status = p_status,
        pause_reason = case when p_status = 'paused' then v_reason else null end,
        started_at = case when p_status in ('doing','paused','done') then coalesce(a.started_at, now()) else a.started_at end,
        completed_at = case when p_status = 'done' then now() else null end,
        updated_at = now()
    where a.task_id = p_task_id;

    insert into public.task_status_history(task_id, changed_by, old_status, new_status, reason)
    values (p_task_id, v_actor, v_task_old_status, p_status, v_reason);
  else
    select a.status into v_old_status
    from public.task_assignees a
    where a.task_id = p_task_id
      and a.employee_id = v_actor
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
        started_at = case when p_status in ('doing','paused','done') then coalesce(a.started_at, now()) else a.started_at end,
        completed_at = case when p_status = 'done' then now() else null end,
        updated_at = now()
    where a.task_id = p_task_id and a.employee_id = v_actor;

    insert into public.task_status_history(task_id, changed_by, old_status, new_status, reason)
    values (p_task_id, v_actor, v_old_status, p_status, v_reason);
  end if;

  select count(*),
         count(*) filter (where a.status = 'done'),
         count(*) filter (where a.status = 'doing'),
         count(*) filter (where a.status = 'paused')
    into v_assignee_count, v_done_count, v_doing_count, v_paused_count
  from public.task_assignees a
  where a.task_id = p_task_id;

  v_summary_status := case
    when v_assignee_count > 0 and v_done_count = v_assignee_count then 'done'
    when v_doing_count > 0 then 'doing'
    when v_paused_count > 0 then 'paused'
    -- A partially completed multi-assignee task is no longer "todo".
    when v_done_count > 0 then 'doing'
    else 'todo'
  end;

  update public.tasks t
  set status = v_summary_status,
      pause_reason = case when v_summary_status = 'paused' then v_reason else null end,
      updated_at = now()
  where t.id = p_task_id;
end;
$function$;

revoke all on function public.update_task_status(uuid,text,text) from public, anon;
grant execute on function public.update_task_status(uuid,text,text) to authenticated;
