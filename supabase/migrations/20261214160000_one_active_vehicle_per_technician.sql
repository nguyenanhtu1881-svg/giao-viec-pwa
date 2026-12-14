-- Enforce one running vehicle per technician, including concurrent start/resume requests.
-- Assigned and paused vehicles remain available in the technician's queue.
begin;

-- If the pre-existing database already contains multiple running vehicles
-- for one technician, keep the earliest start running and pause the rest with
-- an explicit audit event before enforcing the invariant.
with ranked_running as (
  select
    a.vehicle_intake_id,
    a.technician_id,
    row_number() over (
      partition by a.technician_id
      order by a.started_at asc nulls last, a.vehicle_intake_id asc
    ) as running_rank
  from public.vehicle_intake_technicians a
  where a.status = 'in_progress'
    and a.unassigned_at is null
),
paused_duplicates as (
  update public.vehicle_intake_technicians a
  set status = 'paused',
      pause_reason = 'Tự động tạm dừng để bảo đảm mỗi kỹ thuật viên chỉ làm một xe tại một thời điểm.',
      updated_at = now()
  from ranked_running r
  where r.running_rank > 1
    and a.vehicle_intake_id = r.vehicle_intake_id
    and a.technician_id = r.technician_id
  returning a.vehicle_intake_id, a.technician_id
)
insert into public.vehicle_intake_technician_events (
  vehicle_intake_id, technician_id, actor_id, actor_role,
  event_type, previous_status, new_status, reason
)
select
  p.vehicle_intake_id, p.technician_id, null, 'system',
  'paused', 'in_progress', 'paused',
  'Tự động tạm dừng xe thứ hai trở đi để bảo đảm một KTV chỉ chạy một đồng hồ.';
from paused_duplicates p;

create unique index if not exists vehicle_intake_technicians_one_running_vehicle_per_tech
  on public.vehicle_intake_technicians (technician_id)
  where status = 'in_progress'
    and unassigned_at is null;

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
  v_locked_technician_id uuid;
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

  -- Serialize every start/resume action for this technician across all vehicles.
  -- Locking the stable profile row prevents two concurrent RPCs from starting
  -- different vehicles at the same time.
  select p.id
    into v_locked_technician_id
  from public.profiles p
  where p.id = v_actor
    and p.role = 'employee'
    and p.active = true
    and p.work_role = 'technician'
  for update;

  if not found then
    raise exception 'Tài khoản kỹ thuật viên không còn hoạt động.';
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

  -- A technician may have several assigned vehicles, but only one may
  -- be running. Paused/assigned vehicles do not occupy the active slot.
  if p_status = 'in_progress' and exists (
    select 1
    from public.vehicle_intake_technicians other_assignment
    where other_assignment.technician_id = v_actor
      and other_assignment.unassigned_at is null
      and other_assignment.status = 'in_progress'
      and other_assignment.vehicle_intake_id <> p_vehicle_intake_id
  ) then
    raise exception 'Bạn đang thực hiện một xe khác. Vui lòng tạm dừng hoặc hoàn thành xe đó trước khi bắt đầu xe này.';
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

commit;

commit;
