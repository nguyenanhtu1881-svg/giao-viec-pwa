-- Enforce technician-account integrity in the database, including concurrent
-- profile changes and dispatch/status RPCs that waited for a profile lock.
begin;

create or replace function public.prevent_technician_profile_change_with_open_assignments()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if old.role = 'employee'
     and old.work_role = 'technician'
     and old.active = true
     and (
       new.role is distinct from 'employee'
       or new.work_role is distinct from 'technician'
       or new.active is not true
     )
     and exists (
       select 1
       from public.vehicle_intake_technicians a
       where a.technician_id = old.id
         and a.unassigned_at is null
         and a.status in ('assigned','in_progress','paused')
     ) then
    raise exception 'Không thể khóa hoặc đổi vai trò kỹ thuật viên khi còn phân công xe chưa hoàn thành.';
  end if;
  return new;
end;
$function$;

drop trigger if exists prevent_technician_profile_change_with_open_assignments_trigger on public.profiles;
create trigger prevent_technician_profile_change_with_open_assignments_trigger
before update of role, work_role, active on public.profiles
for each row
execute function public.prevent_technician_profile_change_with_open_assignments();

-- The profile row is the serialization lock. Recheck technician eligibility
-- after acquiring it, not only before waiting for it.
do $migration$
declare
  v_definition text;
  v_signature regprocedure;
  v_anchor text;
  v_guard text := $guard$
  if not exists (
    select 1 from public.profiles p
    where p.id = any(coalesce(p_technician_ids, array[]::uuid[]))
      and p.active is true
      and p.role = 'employee'
      and p.work_role = 'technician'
    group by p.id
    having count(*) = 1
  ) or (
    select count(distinct p.id)
    from public.profiles p
    where p.id = any(coalesce(p_technician_ids, array[]::uuid[]))
      and p.active is true
      and p.role = 'employee'
      and p.work_role = 'technician'
  ) <> cardinality(coalesce(p_technician_ids, array[]::uuid[])) then
    raise exception 'Tài khoản kỹ thuật viên đã bị khóa hoặc đổi vai trò. Vui lòng tải lại và phân công lại.';
  end if;

$guard$;
begin
  -- Reassignment: lock profiles, then revalidate all requested technicians.
  v_signature := 'public.replace_vehicle_intake_technicians(uuid,uuid[])'::regprocedure;
  v_definition := pg_get_functiondef(v_signature);
  v_anchor := E'  for update;\n\n  select i.status, i.cleanup_claimed_at';
  if position(v_anchor in v_definition) = 0 then
    raise exception 'Could not locate reassignment profile-lock boundary.';
  end if;
  v_definition := replace(v_definition, v_anchor, E'  for update;\n\n' || v_guard || E'  select i.status, i.cleanup_claimed_at');
  execute v_definition;

  -- Admin/manager dispatch: lock profiles, then revalidate before vehicle locks.
  v_signature := 'public.admin_dispatch_vehicle_intake_technicians(uuid,uuid[],boolean)'::regprocedure;
  v_definition := pg_get_functiondef(v_signature);
  v_anchor := E'  for update;\n\n  perform i.id';
  if position(v_anchor in v_definition) = 0 then
    raise exception 'Could not locate dispatch profile-lock boundary.';
  end if;
  v_definition := replace(v_definition, v_anchor, E'  for update;\n\n' || v_guard || E'  perform i.id');
  execute v_definition;
end
$migration$;

-- Technician status RPC: recheck own role/activity after acquiring own profile lock.
do $migration$
declare
  v_definition text;
  v_signature regprocedure := 'public.update_vehicle_intake_technician_status(uuid,text,text)'::regprocedure;
  v_anchor text := E'  for update;\n\n  if p_status = ''in_progress''';
  v_guard text := $guard$
  if not exists (
    select 1 from public.profiles p
    where p.id = v_actor
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'technician'
  ) then
    raise exception 'Tài khoản không còn quyền kỹ thuật viên đang hoạt động.';
  end if;

$guard$;
begin
  v_definition := pg_get_functiondef(v_signature);
  if position(v_anchor in v_definition) = 0 then
    raise exception 'Could not locate technician status profile-lock boundary.';
  end if;
  v_definition := replace(v_definition, v_anchor, E'  for update;\n\n' || v_guard || E'  if p_status = ''in_progress''');
  execute v_definition;
end
$migration$;

commit;
