-- تحديث كامل: setup3 + setup4 + setup5 (آمن لو شغّلته أكثر من مرة)

-- ===== setup3 =====
-- شغّل هذا الملف بعد setup.sql و setup2.sql (آمن حتى لو كانت قاعدتك تعمل سابقاً)
-- يضيف: تصنيف السائقين (رجال / نساء)، التقييمات، عدد الرحلات

alter table drivers add column if not exists gender text not null default 'male' check (gender in ('male','female'));
alter table drivers add column if not exists rating_sum int not null default 0;
alter table drivers add column if not exists rating_cnt int not null default 0;
alter table drivers add column if not exists rides_done int not null default 0;
alter table rides   add column if not exists rating int check (rating between 1 and 5);

grant insert(gender) on drivers to authenticated;
grant select(gender, rating_sum, rating_cnt, rides_done) on drivers to anon;

-- إنهاء الرحلة يزيد عداد الرحلات
create or replace function set_ride(rid uuid, st text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if st not in ('arrived','done','cancelled') then raise exception 'حالة غير صحيحة'; end if;
  update rides set status = st where id = rid and driver_id = auth.uid() and status in ('pending','arrived');
  if not found then raise exception 'غير مسموح'; end if;
  if st in ('done','cancelled') then update drivers set busy = false where id = auth.uid(); end if;
  if st = 'done' then update drivers set rides_done = rides_done + 1 where id = auth.uid(); end if;
end $$;

-- معلومات الرحلة للزبون (تشمل التقييم)
drop function if exists ride_info(uuid);
create function ride_info(rid uuid) returns table(status text, fare numeric, dphone text, rating int)
language sql security definer set search_path = public as $$
  select r.status, r.fare, d.phone, r.rating from rides r join drivers d on d.id = r.driver_id where r.id = rid $$;

-- تقييم السائق من الزبون (مرة واحدة بعد انتهاء الرحلة)
create or replace function rate_ride(rid uuid, s int) returns void
language plpgsql security definer set search_path = public as $$
declare did uuid;
begin
  if s < 1 or s > 5 then raise exception 'التقييم من 1 إلى 5'; end if;
  update rides set rating = s where id = rid and status = 'done' and rating is null returning driver_id into did;
  if did is null then raise exception 'لا يمكن التقييم'; end if;
  update drivers set rating_sum = rating_sum + s, rating_cnt = rating_cnt + 1 where id = did;
end $$;

-- الإدارة: تعديل تصنيف السائق
create or replace function admin_set_gender(d uuid, g text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  if g not in ('male','female') then raise exception 'تصنيف غير صحيح'; end if;
  update drivers set gender = g where id = d;
end $$;

grant execute on function ride_info(uuid), rate_ride(uuid,int) to anon, authenticated;
grant execute on function set_ride(uuid,text), admin_set_gender(uuid,text) to authenticated;

-- ===== setup4 =====
-- شغّل هذا الملف بعد setup3.sql
-- يضيف: فئات السيارات (اقتصادي/مريح/عائلي) والتسعير حسب الفئة، وتسجيل مسار حركة السائق لمراقبة الإدارة

alter table drivers add column if not exists car_class text not null default 'economy' check (car_class in ('economy','comfort','family'));
grant insert(car_class) on drivers to authenticated;
grant select(car_class) on drivers to anon;

alter table settings add column if not exists comfort_mult numeric not null default 1.3;
alter table settings add column if not exists family_mult numeric not null default 1.6;

-- الحجز: السعر يُحسب حسب فئة سيارة السائق
create or replace function book_ride(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare s settings; k numeric; m numeric; cc text; v_fare numeric; v_com numeric; bal numeric; r uuid;
begin
  select * into s from settings;
  select car_class into cc from drivers where id = d;
  m := case cc when 'comfort' then s.comfort_mult when 'family' then s.family_mult else 1 end;
  k := round((12742*asin(sqrt(power(sin(radians(dla-la)/2),2)+cos(radians(la))*cos(radians(dla))*power(sin(radians(dlo-lo)/2),2)))*1.3)::numeric,1);
  v_fare := round((s.base + s.per_km*k) * m, 1);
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

create or replace function admin_settings(b numeric, k numeric, p numeric, cm numeric, fm numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update settings set base = b, per_km = k, pct = p, comfort_mult = cm, family_mult = fm;
end $$;
grant execute on function admin_settings(numeric,numeric,numeric,numeric,numeric) to authenticated;

-- مسار حركة السائق أثناء الرحلة (يراه المدير فقط)
create table if not exists driver_track(
  id bigserial primary key,
  driver_id uuid not null references drivers on delete cascade,
  ride_id uuid references rides on delete set null,
  lat double precision not null, lng double precision not null,
  at timestamptz not null default now());
create index if not exists driver_track_ride on driver_track(ride_id, at);
alter table driver_track enable row level security;
revoke all on driver_track from anon, authenticated;
grant insert(driver_id, ride_id, lat, lng) on driver_track to authenticated;
grant select on driver_track to authenticated;
grant usage on sequence driver_track_id_seq to authenticated;
drop policy if exists tr_ins on driver_track;
create policy tr_ins on driver_track for insert to authenticated with check (driver_id = auth.uid());
drop policy if exists tr_adm on driver_track;
create policy tr_adm on driver_track for select to authenticated using (is_admin());

-- ===== setup5 =====
-- شغّل هذا الملف بعد setup4.sql
-- العمولة 20% + ملاحظة على كل عملية شحن/خصم (كشف حساب واضح)

update settings set pct = 20;
alter table settings alter column pct set default 20;

alter table transactions add column if not exists note text;

create or replace function admin_topup(d uuid, amt numeric, note text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  if amt is null or amt = 0 then raise exception 'المبلغ غير صحيح'; end if;
  insert into transactions(driver_id,amount,kind,note)
    values (d, amt, case when amt >= 0 then 'topup' else 'adjust' end, left(note, 120));
end $$;
grant execute on function admin_topup(uuid,numeric,text) to authenticated;
