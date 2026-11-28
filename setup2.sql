-- شغليه بعد setup.sql
alter table drivers add column plate text not null default '';
alter table rides add column dlat double precision, add column dlng double precision,
  add column dist_km numeric, add column commission numeric not null default 0;
grant insert(plate) on drivers to authenticated;

create table settings(id int primary key default 1 check (id = 1),
  base numeric not null default 3, per_km numeric not null default 1.5, pct numeric not null default 10);
insert into settings default values;
create table admins(user_id uuid primary key references auth.users on delete cascade);
alter table settings enable row level security;
alter table admins enable row level security;
revoke all on settings, admins from anon, authenticated;
grant select on settings to anon, authenticated;
create policy s_sel on settings for select using (true);

create function is_admin() returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from admins where user_id = auth.uid()) $$;
grant execute on function is_admin() to authenticated;

create policy d_adm on drivers for select to authenticated using (is_admin());
create policy r_adm on rides for select to authenticated using (is_admin());
create policy t_adm on transactions for select to authenticated using (is_admin());

-- رقم السواق ما يظهرش للزبائن (الزائر) إلا بعد الحجز
revoke select on drivers from anon;
grant select(id,name,car,plate,lat,lng,available,busy,approved,updated_at) on drivers to anon;

-- الحجز: النظام يحسب الأجرة والعمولة ويخصمها فوراً من رصيد السواق
drop function book_ride(uuid,text,text,double precision,double precision);
create function book_ride(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare s settings; k numeric; v_fare numeric; v_com numeric; bal numeric; r uuid;
begin
  select * into s from settings;
  k := round((12742*asin(sqrt(power(sin(radians(dla-la)/2),2)+cos(radians(la))*cos(radians(dla))*power(sin(radians(dlo-lo)/2),2)))*1.3)::numeric,1);
  v_fare := round(s.base + s.per_km*k, 1);
  v_com := round(v_fare*s.pct/100, 2);
  select coalesce(sum(amount),0) into bal from transactions where driver_id = d;
  if bal < v_com then return null; end if;
  update drivers set available = false, busy = true where id = d and approved and available;
  if not found then return null; end if;
  insert into rides(driver_id,cname,cphone,clat,clng,dlat,dlng,dist_km,fare,commission)
    values (d, left(n,60), left(p,20), la, lo, dla, dlo, k, v_fare, v_com) returning id into r;
  insert into transactions(driver_id,amount,kind) values (d, -v_com, 'commission');
  return r;
end $$;

drop function ride_info(uuid);
create function ride_info(rid uuid) returns table(status text, fare numeric, dphone text)
language sql security definer set search_path = public as $$
  select r.status, r.fare, d.phone from rides r join drivers d on d.id = r.driver_id where r.id = rid $$;

-- السواق: وصلت / انتهت / إلغاء (إلغاء السواق ما يرجعش العمولة)
drop function set_ride(uuid,text,numeric);
create function set_ride(rid uuid, st text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if st not in ('arrived','done','cancelled') then raise exception 'حالة غير صحيحة'; end if;
  update rides set status = st where id = rid and driver_id = auth.uid() and status in ('pending','arrived');
  if not found then raise exception 'غير مسموح'; end if;
  if st in ('done','cancelled') then update drivers set busy = false where id = auth.uid(); end if;
end $$;

-- الزبون يلغي قبل وصول السواق: العمولة ترجع للسواق
create function cancel_ride(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid and status = 'pending' for update;
  if not found then raise exception 'ما ينفعش الإلغاء الحين'; end if;
  update rides set status = 'cancelled' where id = rid;
  insert into transactions(driver_id,amount,kind) values (r.driver_id, r.commission, 'refund');
  update drivers set busy = false where id = r.driver_id;
end $$;

-- دوال الإدارة
create function admin_approve(d uuid, ok boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update drivers set approved = ok, available = (available and ok) where id = d;
end $$;
create function admin_topup(d uuid, amt numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  insert into transactions(driver_id,amount,kind) values (d, amt, case when amt >= 0 then 'topup' else 'adjust' end);
end $$;
create function admin_settings(b numeric, k numeric, p numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update settings set base = b, per_km = k, pct = p;
end $$;

grant execute on function book_ride(uuid,text,text,double precision,double precision,double precision,double precision),
  ride_info(uuid), cancel_ride(uuid) to anon, authenticated;
grant execute on function set_ride(uuid,text), admin_approve(uuid,boolean), admin_topup(uuid,numeric),
  admin_settings(numeric,numeric,numeric) to authenticated;

-- مستندات السواقين (خاصة): كل سواق يرفع ملفاته، وأنتِ فقط تشوفيها
insert into storage.buckets(id,name,public) values ('docs','docs',false) on conflict do nothing;
create policy docs_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy docs_upd on storage.objects for update to authenticated
  using (bucket_id = 'docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy docs_sel on storage.objects for select to authenticated
  using (bucket_id = 'docs' and ((storage.foldername(name))[1] = auth.uid()::text or is_admin()));

-- خلي نفسك أدمن (بعد ما تسجلي حساب سواق برقمك):
-- insert into admins select id from auth.users where email = '0910000000@taxi.app';
