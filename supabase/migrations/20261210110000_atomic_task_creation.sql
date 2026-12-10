-- Create a task and its complete assignee set in one database transaction.
-- This prevents orphan tasks when any assignee row cannot be inserted.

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
  v_task_id uuid;
begin
  if v_actor is null then
    raise exception 'Bạn cần đăng nhập.';
  end if;

  if not exists (
    select 1
    from public.profiles p
    where p.id = v_actor
      and p.role = 'admin'
      and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được giao việc.';
  end if;

  if p_title is null or char_length(btrim(p_title)) not between 1 and 140 then
    raise exception 'Tên công việc phải có từ 1 đến 140 ký tự.';
  end if;

  if p_due_at is null then
    raise exception 'Vui lòng chọn hạn hoàn thành.';
  end if;

  if p_priority is null or p_priority not in ('normal', 'high') then
    raise exception 'Mức ưu tiên không hợp lệ.';
  end if;

  if p_employee_ids is null or cardinality(p_employee_ids) = 0 then
    raise exception 'Vui lòng chọn ít nhất một nhân viên.';
  end if;

  if exists (
    select 1
    from unnest(p_employee_ids) as selected(employee_id)
    left join public.profiles p on p.id = selected.employee_id
    where selected.employee_id is null
       or p.id is null
       or p.active is distinct from true
       or p.role <> 'employee'
  ) then
    raise exception 'Danh sách có nhân viên không tồn tại, đã khóa hoặc không hợp lệ.';
  end if;

  if cardinality(p_employee_ids) <> (
    select count(distinct selected.employee_id)
    from unnest(p_employee_ids) as selected(employee_id)
  ) then
    raise exception 'Danh sách nhân viên bị trùng.';
  end if;

  insert into public.tasks (
    title, notes, due_at, priority, assignee_id, created_by
  )
  values (
    btrim(p_title),
    nullif(btrim(p_notes), ''),
    p_due_at,
    p_priority,
    p_employee_ids[1],
    v_actor
  )
  returning id into v_task_id;

  insert into public.task_assignees (task_id, employee_id)
  select v_task_id, selected.employee_id
  from unnest(p_employee_ids) as selected(employee_id);

  return v_task_id;
end;
$function$;

revoke all on function public.create_task_with_assignees(text,text,timestamptz,text,uuid[]) from public, anon;
grant execute on function public.create_task_with_assignees(text,text,timestamptz,text,uuid[]) to authenticated;
