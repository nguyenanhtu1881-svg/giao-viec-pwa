-- Isolated retail quote access and reply regression.
begin;
insert into auth.users(id,email) values
('70000000-0000-0000-0000-000000000001','retail-a@example.invalid'),
('70000000-0000-0000-0000-000000000002','retail-b@example.invalid'),
('70000000-0000-0000-0000-000000000003','retail-clerk@example.invalid'),
('70000000-0000-0000-0000-000000000004','retail-tech@example.invalid');
insert into public.profiles(id,full_name,email,role,active,work_role) values
('70000000-0000-0000-0000-000000000001','A','retail-a@example.invalid','employee',true,'intake'),
('70000000-0000-0000-0000-000000000002','B','retail-b@example.invalid','employee',true,'intake'),
('70000000-0000-0000-0000-000000000003','Clerk','retail-clerk@example.invalid','employee',true,'parts_clerk'),
('70000000-0000-0000-0000-000000000004','Tech','retail-tech@example.invalid','employee',true,'technician')
on conflict(id) do update set role=excluded.role,active=excluded.active,work_role=excluded.work_role;
set local role authenticated;
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000001',true);
insert into public.retail_part_quotes(id,description) values ('71000000-0000-0000-0000-000000000001','Test quote');
do $$ begin
 if (select count(*) from public.retail_part_quotes where id='71000000-0000-0000-0000-000000000001') <> 1 then raise exception 'Owner cannot read'; end if;
 begin perform public.reply_retail_part_quote('71000000-0000-0000-0000-000000000001','invalid'); raise exception 'Advisor replied'; exception when raise_exception then if sqlerrm='Advisor replied' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000002',true);
do $$ begin if exists(select 1 from public.retail_part_quotes where id='71000000-0000-0000-0000-000000000001') then raise exception 'Other advisor can read'; end if; end $$;
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000004',true);
do $$ begin if exists(select 1 from public.retail_part_quotes where id='71000000-0000-0000-0000-000000000001') then raise exception 'Technician can read'; end if; end $$;
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000003',true);
select public.reply_retail_part_quote('71000000-0000-0000-0000-000000000001','Test response');
do $$ begin
 if not exists(select 1 from public.retail_part_quotes where id='71000000-0000-0000-0000-000000000001' and status='quoted' and reply='Test response' and quoted_by=auth.uid() and quoted_at is not null) then raise exception 'Reply missing'; end if;
 begin perform public.reply_retail_part_quote('71000000-0000-0000-0000-000000000001','duplicate'); raise exception 'Duplicate reply accepted'; exception when raise_exception then if sqlerrm='Duplicate reply accepted' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000001',true);
do $$ begin if not exists(select 1 from public.retail_part_quotes where id='71000000-0000-0000-0000-000000000001' and status='quoted') then raise exception 'Owner cannot see reply'; end if; end $$;
rollback;
