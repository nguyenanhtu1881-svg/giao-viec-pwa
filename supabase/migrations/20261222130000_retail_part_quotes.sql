begin;
create table public.retail_part_quotes (
 id uuid primary key default gen_random_uuid(),
 advisor_id uuid not null default auth.uid() references public.profiles(id),
 description text not null check (char_length(trim(description)) between 1 and 2000),
 created_at timestamptz not null default now(),
 status text not null default 'pending' check (status in ('pending','quoted')),
 reply text check (char_length(reply) <= 2000),
 quoted_at timestamptz, quoted_by uuid references public.profiles(id),
 check ((status='pending' and reply is null and quoted_at is null and quoted_by is null)
 or (status='quoted' and reply is not null and char_length(trim(reply)) > 0 and quoted_at is not null and quoted_by is not null))
);
alter table public.retail_part_quotes enable row level security;
revoke all on public.retail_part_quotes from public, anon, authenticated;
grant select on public.retail_part_quotes to authenticated;
grant insert (id, description) on public.retail_part_quotes to authenticated;
create policy retail_quote_read on public.retail_part_quotes for select to authenticated using (
 exists (select 1 from public.profiles p where p.id=auth.uid() and p.active and
 (p.role='admin' or (p.role='employee' and (p.work_role in ('manager','parts_clerk') or (p.work_role='intake' and advisor_id=auth.uid())))))
);
create policy retail_quote_create on public.retail_part_quotes for insert to authenticated with check (
 advisor_id=auth.uid() and exists (select 1 from public.profiles p where p.id=auth.uid() and p.active and p.role='employee' and p.work_role='intake')
);
create function public.reply_retail_part_quote(p_id uuid, p_reply text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.profiles p where p.id=auth.uid() and p.active and p.role='employee' and p.work_role='parts_clerk') then raise exception 'Không có quyền báo giá'; end if;
 if p_reply is null or char_length(trim(p_reply)) not between 1 and 2000 then raise exception 'Nội dung báo giá không hợp lệ'; end if;
 update public.retail_part_quotes set status='quoted', reply=trim(p_reply), quoted_at=now(), quoted_by=auth.uid() where id=p_id and status='pending';
 if not found then raise exception 'Yêu cầu đã được xử lý hoặc không tồn tại'; end if;
end $$;
revoke all on function public.reply_retail_part_quote(uuid,text) from public, anon;
grant execute on function public.reply_retail_part_quote(uuid,text) to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values ('retail-part-quotes','retail-part-quotes',false,8388608,array['image/jpeg','image/png','image/webp']);
create policy retail_quote_image_insert on storage.objects for insert to authenticated with check (
 bucket_id='retail-part-quotes' and (storage.foldername(name))[1]=auth.uid()::text
 and exists(select 1 from public.retail_part_quotes q where q.id::text=(storage.foldername(name))[2] and q.advisor_id=auth.uid() and q.status='pending')
);
create policy retail_quote_image_read on storage.objects for select to authenticated using (
 bucket_id='retail-part-quotes' and exists(select 1 from public.retail_part_quotes q where q.id::text=(storage.foldername(name))[2] and q.advisor_id::text=(storage.foldername(name))[1])
);
commit;
