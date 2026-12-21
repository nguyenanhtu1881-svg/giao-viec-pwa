-- Add a read-only warehouse role. It can review all vehicle records and their
-- original intake images, but receives no dispatch, staff, or vehicle-write access.
begin;
alter table public.profiles drop constraint if exists profiles_work_role_check;
alter table public.profiles add constraint profiles_work_role_check
  check (work_role in ('unassigned','intake','technician','manager','warehouse','parts_clerk'));

create or replace function public.is_active_warehouse_staff()
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'employee'
      and p.work_role = 'warehouse' and p.active = true
  );
$function$;
revoke all on function public.is_active_warehouse_staff() from public, anon;
grant execute on function public.is_active_warehouse_staff() to authenticated;

create policy "active warehouse staff read all vehicle intakes"
on public.vehicle_intakes for select to authenticated
using (public.is_active_warehouse_staff());
create policy "active warehouse staff read vehicle assignments"
on public.vehicle_intake_technicians for select to authenticated
using (public.is_active_warehouse_staff());
create policy "active warehouse staff read technician events"
on public.vehicle_intake_technician_events for select to authenticated
using (public.is_active_warehouse_staff());
create policy "active warehouse staff read intake images"
on storage.objects for select to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and public.is_active_warehouse_staff()
  and exists (select 1 from public.vehicle_intakes i where i.image_path = storage.objects.name)
);

-- Keep username persistence and every supported signup role when this later
-- migration replaces the shared Auth trigger. Requested roles remain pending
-- employee profiles; they never grant activation or Admin privileges.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_requested_work_role text := coalesce(new.raw_user_meta_data->>'requested_work_role','unassigned');
  v_username text := lower(btrim(coalesce(new.raw_user_meta_data->>'username','')));
begin
  if v_requested_work_role not in ('intake','technician','parts_clerk','manager','warehouse') then
    v_requested_work_role := 'unassigned';
  end if;

  -- Preserve compatibility with trusted legacy Auth creation paths that omit
  -- signup metadata, while ensuring every profile receives a usable username.
  if v_username = '' then
    v_username := lower(regexp_replace(split_part(coalesce(new.email,''),'@',1),'[^a-zA-Z0-9._-]','','g'));
    if length(v_username) < 3 then
      v_username := 'user_' || left(replace(new.id::text,'-',''),6);
    end if;
    v_username := left(v_username,32);
  end if;
  if v_username !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    raise exception 'Tên tài khoản không hợp lệ.';
  end if;

  insert into public.profiles(id,full_name,email,username,role,active,work_role)
  values(new.id,coalesce(new.raw_user_meta_data->>'full_name',''),new.email,v_username,'employee',false,v_requested_work_role)
  on conflict (id) do nothing;
  return new;
end;
$$;
grant execute on function public.handle_new_user() to supabase_auth_admin;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
commit;
