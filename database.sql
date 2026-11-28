-- =====================================================================
--  بنغازي تاكسي: قاعدة البيانات الكاملة في ملف واحد (النسخة 3)
--  شغّل هذا الملف كاملاً مرة واحدة في Supabase > SQL Editor.
--  آمن للتشغيل أكثر من مرة، ويصلح للمشروع الجديد وللمشروع القديم
--  (لا يحذف بياناتك). كله داخل عملية واحدة: لو حصل خطأ يتراجع كل شيء.
-- =====================================================================
begin;

-- =====================================================================
-- 1) الجداول والأعمدة
-- =====================================================================
create table if not exists drivers(
  id uuid primary key references auth.users on delete cascade,
  name text not null, phone text not null, car text not null,
  approved boolean not null default false,
  available boolean not null default false,
  busy boolean not null default false,
  lat double precision, lng double precision,
  updated_at timestamptz not null default now());
alter table drivers add column if not exists plate text not null default '';
alter table drivers add column if not exists gender text not null default 'male' check (gender in ('male','female'));
alter table drivers add column if not exists rating_sum int not null default 0;
alter table drivers add column if not exists rating_cnt int not null default 0;
alter table drivers add column if not exists rides_done int not null default 0;
alter table drivers add column if not exists car_class text not null default 'economy' check (car_class in ('economy','comfort','family'));
alter table drivers add column if not exists work_from smallint not null default 8 check (work_from between 0 and 23);
alter table drivers add column if not exists work_to smallint not null default 22 check (work_to between 1 and 24);

create table if not exists rides(
  id uuid primary key default gen_random_uuid(),
  driver_id uuid references drivers,
  cname text, cphone text, clat double precision, clng double precision,
  status text not null default 'pending', fare numeric,
  created_at timestamptz not null default now());
alter table rides add column if not exists dlat double precision;
alter table rides add column if not exists dlng double precision;
alter table rides add column if not exists dist_km numeric;
alter table rides add column if not exists commission numeric not null default 0;
alter table rides add column if not exists rating int check (rating between 1 and 5);
alter table rides add column if not exists scheduled_at timestamptz;
alter table rides add column if not exists reminded boolean not null default false;
-- رمز مستقل لرابط مشاركة الرحلة (لا يصلح للإلغاء أو التقييم أو الطوارئ)
alter table rides add column if not exists share_token uuid not null default gen_random_uuid();
alter table rides add column if not exists pending_at timestamptz not null default now();
alter table rides add column if not exists arrived_at timestamptz;
alter table rides add column if not exists refunded boolean not null default false;
alter table rides add column if not exists cancel_reason text;

create table if not exists transactions(
  id bigserial primary key,
  driver_id uuid not null references drivers,
  amount numeric not null, kind text not null,
  created_at timestamptz not null default now());
alter table transactions add column if not exists note text;
alter table transactions add column if not exists ride_id uuid;

create table if not exists settings(
  id int primary key default 1 check (id = 1),
  base numeric not null default 3, per_km numeric not null default 1.5, pct numeric not null default 20);
alter table settings alter column pct set default 20;
alter table settings add column if not exists comfort_mult numeric not null default 1.3;
alter table settings add column if not exists family_mult numeric not null default 1.6;
alter table settings add column if not exists sos_phone text not null default '';
-- دقة موقع السائق الذي يراه الزبائن قبل الحجز (عدد الخانات العشرية: 2 تقريباً 1 كم)
alter table settings add column if not exists loc_prec smallint not null default 2 check (loc_prec between 0 and 4);
insert into settings(id) values (1) on conflict do nothing;

create table if not exists admins(user_id uuid primary key references auth.users on delete cascade);

create table if not exists driver_track(
  id bigserial primary key,
  driver_id uuid not null references drivers on delete cascade,
  ride_id uuid references rides on delete set null,
  lat double precision not null, lng double precision not null,
  at timestamptz not null default now());

create table if not exists sos_alerts(
  id bigserial primary key,
  ride_id uuid references rides on delete set null,
  who text not null check (who in ('customer','driver')),
  lat double precision, lng double precision,
  handled boolean not null default false,
  created_at timestamptz not null default now());

-- سجل محاولات الحجز (للحد من الإزعاج) وسجل بلاغات "الزبون لا يرد"
create table if not exists rate_log(key text not null, at timestamptz not null default now());
create table if not exists phone_strikes(
  id bigserial primary key,
  phone text not null, ride_id uuid, at timestamptz not null default now());

create index if not exists rides_driver_status on rides(driver_id, status);
create index if not exists rides_phone_status on rides(cphone, status);
create index if not exists rides_active on rides(status) where status in ('pending','arrived','sched','booked');
create unique index if not exists rides_share_token on rides(share_token);
create index if not exists tx_driver on transactions(driver_id);
create index if not exists driver_track_ride on driver_track(ride_id, at);
create index if not exists driver_track_at on driver_track(at);
create index if not exists rate_log_key on rate_log(key, at);
create index if not exists strikes_phone on phone_strikes(phone, at);

-- =====================================================================
-- 2) دالة الإدارة (تُستخدم في سياسات الأمان)
-- =====================================================================
create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from admins where user_id = auth.uid()) $$;

-- =====================================================================
-- 3) الصلاحيات وسياسات الأمان (RLS)
-- =====================================================================
alter table drivers enable row level security;
alter table rides enable row level security;
alter table transactions enable row level security;
alter table settings enable row level security;
alter table admins enable row level security;
alter table driver_track enable row level security;
alter table sos_alerts enable row level security;
alter table rate_log enable row level security;
alter table phone_strikes enable row level security;

revoke all on drivers, rides, transactions, settings, admins, driver_track, sos_alerts, rate_log, phone_strikes from anon, authenticated;

-- الزوار لا يقرؤون جدول السائقين أبداً: كل شيء عبر الدوال (list_drivers, ride_info)
-- السائق المسجّل يقرأ صفّه فقط، وبدون عمود الهاتف إلا عبر دوال الإدارة
grant select(id, name, car, plate, gender, car_class, approved, available, busy, lat, lng, updated_at,
             rating_sum, rating_cnt, rides_done, work_from, work_to) on drivers to authenticated;
grant insert(id, name, phone, car, plate, gender, car_class, work_from, work_to) on drivers to authenticated;
grant update(name, phone, car, available, lat, lng, updated_at, work_from, work_to) on drivers to authenticated;
grant select on settings to anon, authenticated;
grant select on rides, transactions, sos_alerts, driver_track to authenticated;
grant insert(driver_id, ride_id, lat, lng) on driver_track to authenticated;
grant usage on sequence driver_track_id_seq to authenticated;

drop policy if exists d_sel on drivers;
drop policy if exists d_adm on drivers;
drop policy if exists d_ins on drivers;
drop policy if exists d_upd on drivers;
create policy d_sel on drivers for select to authenticated using (id = auth.uid());
create policy d_ins on drivers for insert to authenticated with check (id = auth.uid());
create policy d_upd on drivers for update to authenticated using (id = auth.uid())
  with check (id = auth.uid() and (not available or
    (select coalesce(sum(amount),0) from transactions where driver_id = auth.uid()) > 0));

drop policy if exists r_sel on rides;
drop policy if exists r_adm on rides;
create policy r_sel on rides for select to authenticated using (driver_id = auth.uid());
create policy r_adm on rides for select to authenticated using (is_admin());

drop policy if exists t_sel on transactions;
drop policy if exists t_adm on transactions;
create policy t_sel on transactions for select to authenticated using (driver_id = auth.uid());
create policy t_adm on transactions for select to authenticated using (is_admin());

drop policy if exists s_sel on settings;
create policy s_sel on settings for select using (true);

drop policy if exists tr_ins on driver_track;
drop policy if exists tr_adm on driver_track;
create policy tr_ins on driver_track for insert to authenticated with check (driver_id = auth.uid());
create policy tr_adm on driver_track for select to authenticated using (is_admin());

drop policy if exists sos_adm on sos_alerts;
create policy sos_adm on sos_alerts for select to authenticated using (is_admin());

-- =====================================================================
-- 4) دوال داخلية (لا يستدعيها أحد من الخارج)
-- =====================================================================
create or replace function _ip() returns text
language plpgsql stable set search_path = public as $$
declare h json; v text;
begin
  begin h := current_setting('request.headers', true)::json; exception when others then h := null; end;
  v := coalesce(h ->> 'cf-connecting-ip', h ->> 'x-real-ip', split_part(coalesce(h ->> 'x-forwarded-for', ''), ',', 1), '');
  return coalesce(nullif(trim(v), ''), 'local');
end $$;

create or replace function _hit(k text, mx int, secs int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from rate_log where key = k and at > now() - make_interval(secs => secs)) >= mx then
    raise exception 'محاولات كثيرة، انتظر قليلاً ثم أعد المحاولة';
  end if;
  insert into rate_log(key) values (k);
end $$;

-- يتحقق من الزبون (اسم، هاتف، حظر، حد المحاولات) ويرجع الهاتف منظّفاً
create or replace function _check_booker(n text, p text) returns text
language plpgsql security definer set search_path = public as $$
declare ph text;
begin
  ph := regexp_replace(coalesce(p, ''), '\D', '', 'g');
  if length(trim(coalesce(n, ''))) < 2 or length(ph) < 9 or length(ph) > 13 then
    raise exception 'اكتب اسمك ورقم هاتفك'; end if;
  if (select count(*) from phone_strikes where phone = ph and at > now() - interval '30 days') >= 3 then
    raise exception 'تم إيقاف الحجز مؤقتاً لهذا الرقم، تواصل مع الإدارة'; end if;
  perform _hit('ip:' || _ip(), 20, 600);
  perform _hit('ph:' || ph, 6, 600);
  return ph;
end $$;

-- يحسب المسافة والأجرة والعمولة (ويرفض الإحداثيات غير المنطقية)
create or replace function _quote(d uuid, la double precision, lo double precision, dla double precision, dlo double precision,
                                  out k numeric, out fare numeric, out com numeric)
language plpgsql stable security definer set search_path = public as $$
declare s settings; cc text; m numeric;
begin
  if la is null or lo is null or dla is null or dlo is null
     or la not between 19 and 34 or dla not between 19 and 34
     or lo not between 9 and 26 or dlo not between 9 and 26 then
    raise exception 'إحداثيات غير صحيحة'; end if;
  select * into s from settings;
  select car_class into cc from drivers where id = d;
  m := case cc when 'comfort' then s.comfort_mult when 'family' then s.family_mult else 1 end;
  k := round((12742 * asin(sqrt(least(1, power(sin(radians(dla - la) / 2), 2)
        + cos(radians(la)) * cos(radians(dla)) * power(sin(radians(dlo - lo) / 2), 2)))) * 1.3)::numeric, 1);
  if k > 150 then raise exception 'المسافة بعيدة جداً'; end if;
  fare := round((s.base + s.per_km * k) * m, 1);
  com := round(fare * s.pct / 100, 2);
end $$;

-- إرجاع عمولة رحلة للسائق (مرة واحدة فقط)
create or replace function _refund(rid uuid, why text) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid for update;
  if not found or r.refunded or r.commission <= 0 then return; end if;
  insert into transactions(driver_id, amount, kind, note, ride_id) values (r.driver_id, r.commission, 'refund', left(why, 120), rid);
  update rides set refunded = true where id = rid;
end $$;

-- تحرير السائق إن لم تبقَ عنده رحلة جارية
create or replace function _free(d uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update drivers set busy = false
   where id = d and not exists (select 1 from rides where driver_id = d and status in ('pending', 'arrived'));
end $$;

-- تنظيف تلقائي: رحلات عالقة، طلبات مسبقة فائتة، سجلات قديمة
create or replace function _sweep() returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  -- السائق لم يصل خلال 45 دقيقة: تُلغى الرحلة وتُرجَع العمولة
  for r in select * from rides where status = 'pending' and pending_at < now() - interval '45 minutes' for update skip locked loop
    update rides set status = 'cancelled', cancel_reason = 'timeout' where id = r.id;
    perform _refund(r.id, 'انتهت مهلة الرحلة');
    perform _free(r.driver_id);
  end loop;
  -- وصل السائق ولم ينهِ الرحلة خلال 6 ساعات: تُغلق دون عمولة مرجعة
  for r in select * from rides where status = 'arrived' and arrived_at < now() - interval '6 hours' for update skip locked loop
    update rides set status = 'cancelled', cancel_reason = 'timeout' where id = r.id;
    perform _free(r.driver_id);
  end loop;
  -- طلب مسبق لم يرد عليه السائق حتى فات موعده
  update rides set status = 'expired' where status = 'sched' and scheduled_at < now();
  -- حجز مؤكد لم يبدأ بعد موعده بساعة ونصف
  for r in select * from rides where status = 'booked' and scheduled_at < now() - interval '90 minutes' for update skip locked loop
    update rides set status = 'missed' where id = r.id;
    perform _refund(r.id, 'حجز فائت');
  end loop;
  if random() < 0.05 then
    delete from rate_log where at < now() - interval '2 hours';
    delete from driver_track where at < now() - interval '30 days';
    delete from phone_strikes where at < now() - interval '90 days';
  end if;
end $$;

-- =====================================================================
-- 5) دوال الزبون (بدون حساب)
-- =====================================================================
-- نسخ قديمة من الدوال (من إصدارات سابقة) تُحذف إن وُجدت
drop function if exists set_ride(uuid, text, numeric);
drop function if exists book_ride(uuid, text, text, double precision, double precision);

-- قائمة السائقين المعتمدين. الموقع تقريبي (لحماية السائقين) ولا يظهر إلا للمتصل أو من في رحلة
drop function if exists list_drivers();
create function list_drivers()
returns table(id uuid, name text, car text, plate text, gender text, car_class text,
              rating_sum int, rating_cnt int, rides_done int, work_from smallint, work_to smallint,
              busy boolean, online boolean, lat double precision, lng double precision, next_booked timestamptz)
language plpgsql security definer set search_path = public as $$
declare pr int;
begin
  perform _sweep();
  select s.loc_prec into pr from settings s;
  return query
  select d.id, d.name, d.car, d.plate, d.gender, d.car_class,
         d.rating_sum, d.rating_cnt, d.rides_done, d.work_from, d.work_to, d.busy,
         (d.available and d.updated_at > now() - interval '2 minutes'),
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes')
              then round(d.lat::numeric, pr)::double precision end,
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes')
              then round(d.lng::numeric, pr)::double precision end,
         (select min(r.scheduled_at) from rides r
           where r.driver_id = d.id and r.status = 'booked' and r.scheduled_at > now() - interval '30 minutes')
  from drivers d where d.approved order by d.name;
end $$;

-- حجز فوري
create or replace function book_ride(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare ph text; q record; bal numeric; r uuid; drv drivers;
begin
  ph := _check_booker(n, p);
  if exists (select 1 from rides where cphone = ph and status in ('pending', 'arrived')) then
    raise exception 'لديك رحلة جارية بالفعل'; end if;
  select * into q from _quote(d, la, lo, dla, dlo);
  select * into drv from drivers where id = d for update;
  if not found or not drv.approved or not drv.available or drv.busy
     or drv.updated_at < now() - interval '3 minutes' then return null; end if;
  if exists (select 1 from rides where driver_id = d and status = 'booked'
             and scheduled_at < now() + interval '45 minutes' and scheduled_at > now() - interval '60 minutes') then return null; end if;
  select coalesce(sum(amount), 0) into bal from transactions where driver_id = d;
  if bal < q.com then return null; end if;
  update drivers set available = false, busy = true where id = d;
  insert into rides(driver_id, cname, cphone, clat, clng, dlat, dlng, dist_km, fare, commission, pending_at)
    values (d, left(trim(n), 60), ph, la, lo, dla, dlo, q.k, q.fare, q.com, now()) returning id into r;
  insert into transactions(driver_id, amount, kind, ride_id) values (d, -q.com, 'commission', r);
  return r;
end $$;

-- طلب حجز مسبق (يحتاج موافقة السائق)
create or replace function book_later(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision, t timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare ph text; q record; wf int; wt int; h numeric; ok boolean; r uuid;
begin
  if t is null then raise exception 'اختر موعد الرحلة'; end if;
  if t < now() + interval '30 minutes' then raise exception 'اختر وقتاً بعد 30 دقيقة على الأقل'; end if;
  if t > now() + interval '7 days' then raise exception 'الحجز المسبق حتى 7 أيام فقط'; end if;
  ph := _check_booker(n, p);
  select work_from, work_to into wf, wt from drivers where id = d and approved;
  if not found then raise exception 'السائق غير متاح للحجز'; end if;
  select * into q from _quote(d, la, lo, dla, dlo);
  h := extract(hour from t at time zone 'Africa/Tripoli') + extract(minute from t at time zone 'Africa/Tripoli') / 60;
  ok := case when wf < wt then h >= wf and h < wt else h >= wf or h < wt end;
  if not ok then raise exception 'هذا الوقت خارج ساعات عمل السائق'; end if;
  if exists (select 1 from rides where driver_id = d and status in ('sched', 'booked')
             and scheduled_at between t - interval '60 minutes' and t + interval '60 minutes') then
    raise exception 'السائق عنده حجز قريب من هذا الوقت، اختر وقتاً آخر'; end if;
  if (select count(*) from rides where driver_id = d and status = 'sched') >= 10 then
    raise exception 'السائق عنده طلبات كثيرة بانتظار الرد، جرّب سائقاً آخر'; end if;
  if (select count(*) from rides where cphone = ph and status in ('sched', 'booked')) >= 3 then
    raise exception 'لديك 3 حجوزات مسبقة قائمة بالفعل'; end if;
  insert into rides(driver_id, cname, cphone, clat, clng, dlat, dlng, dist_km, fare, commission, status, scheduled_at)
    values (d, left(trim(n), 60), ph, la, lo, dla, dlo, q.k, q.fare, q.com, 'sched', t) returning id into r;
  return r;
end $$;

-- حالة الرحلة وبيانات السائق للزبون (المفتاح هو رقم الرحلة السري)
-- موقع السائق لا يظهر إلا أثناء الرحلة، والهاتف خلال يوم من الرحلة
drop function if exists ride_info(uuid);
create function ride_info(rid uuid)
returns table(status text, fare numeric, dphone text, rating int, share_token uuid,
              dname text, car text, plate text, gender text, dr_lat double precision, dr_lng double precision)
language sql security definer set search_path = public as $$
  select r.status, r.fare,
         case when r.status in ('pending', 'arrived') or r.pending_at > now() - interval '1 day' then d.phone end,
         r.rating, r.share_token, d.name, d.car, d.plate, d.gender,
         case when r.status in ('pending', 'arrived') then d.lat end,
         case when r.status in ('pending', 'arrived') then d.lng end
  from rides r join drivers d on d.id = r.driver_id where r.id = rid $$;

-- إلغاء الزبون قبل وصول السائق: العمولة ترجع للسائق
create or replace function cancel_ride(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid and status = 'pending' for update;
  if not found then raise exception 'ما ينفعش الإلغاء الحين'; end if;
  update rides set status = 'cancelled', cancel_reason = 'customer' where id = rid;
  perform _refund(rid, 'إلغاء الزبون');
  perform _free(r.driver_id);
end $$;

-- تقييم السائق (مرة واحدة بعد انتهاء الرحلة)
create or replace function rate_ride(rid uuid, s int) returns void
language plpgsql security definer set search_path = public as $$
declare did uuid;
begin
  if s is null or s < 1 or s > 5 then raise exception 'التقييم من 1 إلى 5'; end if;
  update rides set rating = s where id = rid and status = 'done' and rating is null returning driver_id into did;
  if did is null then raise exception 'لا يمكن التقييم'; end if;
  update drivers set rating_sum = rating_sum + s, rating_cnt = rating_cnt + 1 where id = did;
end $$;

-- حجوزات الزبون المسبقة (بروابطه السرية المحفوظة في جهازه)
drop function if exists my_sched(uuid[]);
create function my_sched(ids uuid[])
returns table(id uuid, status text, fare numeric, scheduled_at timestamptz, did uuid, dname text, car text, plate text, dphone text,
              clat double precision, clng double precision, dlat double precision, dlng double precision)
language sql security definer set search_path = public as $$
  select r.id, r.status, r.fare, r.scheduled_at, d.id, d.name, d.car, d.plate,
         case when r.status in ('booked', 'pending', 'arrived') then d.phone end,
         r.clat::double precision, r.clng::double precision, r.dlat::double precision, r.dlng::double precision
  from rides r join drivers d on d.id = r.driver_id
  where r.id = any(ids[1:20]) and r.scheduled_at is not null order by r.scheduled_at $$;

-- إلغاء حجز مسبق: الزبون (قبل الموعد بساعة) أو السائق. العمولة المخصومة تُرجَع للسائق
create or replace function cancel_sched(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides; mine boolean;
begin
  select * into r from rides where id = rid and status in ('sched', 'booked') for update;
  if not found then raise exception 'لا يمكن إلغاء هذا الحجز'; end if;
  mine := (auth.uid() is not null and auth.uid() = r.driver_id);
  if not mine and r.status = 'booked' and r.scheduled_at < now() + interval '60 minutes' then
    raise exception 'الإلغاء متاح قبل الموعد بساعة على الأقل، تواصل مع السائق'; end if;
  update rides set status = 'cancelled', cancel_reason = case when mine then 'driver' else 'customer' end where id = rid;
  if r.status = 'booked' then perform _refund(rid, 'إلغاء حجز مسبق'); end if;
end $$;

-- زر الطوارئ
create or replace function send_sos(rid uuid, w text, la double precision, lo double precision) returns void
language plpgsql security definer set search_path = public as $$
begin
  if w not in ('customer', 'driver') then raise exception 'بيانات غير صحيحة'; end if;
  if not exists (select 1 from rides where id = rid and status in ('pending', 'arrived')) then raise exception 'لا توجد رحلة جارية'; end if;
  if exists (select 1 from sos_alerts where ride_id = rid and who = w and created_at > now() - interval '1 minute') then return; end if;
  insert into sos_alerts(ride_id, who, lat, lng) values (rid, w, la, lo);
end $$;

-- صفحة متابعة الرحلة للأهل: برابط سري منفصل (share_token) لا يصلح للإلغاء.
-- موقع السائق يظهر أثناء الرحلة فقط، وبعدها تظهر الحالة دون موقع
drop function if exists ride_live(uuid);
create function ride_live(tok uuid)
returns table(status text, dname text, car text, plate text, lat double precision, lng double precision,
              clat double precision, clng double precision, dlat double precision, dlng double precision, upd timestamptz)
language sql security definer stable set search_path = public as $$
  select r.status, d.name, d.car, d.plate,
         case when r.status in ('pending', 'arrived') then d.lat end,
         case when r.status in ('pending', 'arrived') then d.lng end,
         r.clat, r.clng, r.dlat, r.dlng,
         case when r.status in ('pending', 'arrived') then d.updated_at end
  from rides r join drivers d on d.id = r.driver_id
  where r.share_token = tok and r.status in ('pending', 'arrived', 'done', 'cancelled')
    and r.pending_at > now() - interval '1 day' $$;

-- تنظيف يستدعيه التطبيق دورياً (آمن ولا يغيّر شيئاً إلا ما انتهت مهلته)
create or replace function sweep_now() returns void
language plpgsql security definer set search_path = public as $$
begin perform _sweep(); end $$;

-- =====================================================================
-- 6) دوال السائق
-- =====================================================================
-- وصلت / انتهت. (الإلغاء عبر driver_cancel)
create or replace function set_ride(rid uuid, st text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if st = 'cancelled' then perform driver_cancel(rid, 'other'); return; end if;
  if st = 'arrived' then
    update rides set status = 'arrived', arrived_at = now()
      where id = rid and driver_id = auth.uid() and status = 'pending';
    if not found then raise exception 'غير مسموح'; end if;
  elsif st = 'done' then
    update rides set status = 'done'
      where id = rid and driver_id = auth.uid() and status = 'arrived' and arrived_at < now() - interval '1 minute';
    if not found then raise exception 'اضغط «وصلت إلى الزبون» أولاً، ثم أنهِ الرحلة بعد دقيقة على الأقل'; end if;
    update drivers set rides_done = rides_done + 1 where id = auth.uid();
    perform _free(auth.uid());
  else
    raise exception 'حالة غير صحيحة';
  end if;
end $$;

-- إلغاء السائق. السبب noshow = الزبون لا يرد أو الحجز وهمي: تُرجَع العمولة ويُسجَّل بلاغ على رقم الزبون
-- (بعد 3 بلاغات خلال 30 يوماً يُمنع الرقم من الحجز). الأسباب الأخرى لا تُرجَع عمولتها.
create or replace function driver_cancel(rid uuid, reason text) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid and driver_id = auth.uid() and status in ('pending', 'arrived') for update;
  if not found then raise exception 'غير مسموح'; end if;
  if reason = 'noshow' then
    if r.pending_at > now() - interval '5 minutes' then
      raise exception 'انتظر 5 دقائق على الأقل قبل الإبلاغ أن الزبون لا يرد'; end if;
    update rides set status = 'cancelled', cancel_reason = 'noshow' where id = rid;
    perform _refund(rid, 'الزبون لم يرد');
    insert into phone_strikes(phone, ride_id) values (r.cphone, rid);
  else
    update rides set status = 'cancelled', cancel_reason = 'driver' where id = rid;
  end if;
  perform _free(auth.uid());
end $$;

-- السائق يقبل أو يرفض الحجز المسبق (القبول يخصم العمولة)
create or replace function answer_sched(rid uuid, ok boolean) returns void
language plpgsql security definer set search_path = public as $$
declare r rides; bal numeric;
begin
  select * into r from rides where id = rid and driver_id = auth.uid() and status = 'sched' for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if r.scheduled_at < now() then update rides set status = 'expired' where id = rid; return; end if;
  if not ok then update rides set status = 'declined' where id = rid; return; end if;
  select coalesce(sum(amount), 0) into bal from transactions where driver_id = auth.uid();
  if bal < r.commission then raise exception 'رصيدك لا يكفي لقبول الحجز، اشحن رصيدك'; end if;
  insert into transactions(driver_id, amount, kind, note, ride_id) values (auth.uid(), -r.commission, 'commission', 'حجز مسبق', rid);
  update rides set status = 'booked' where id = rid;
end $$;

-- بدء الرحلة المجدولة (قبل موعدها بساعة كحد أقصى)
create or replace function start_sched(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid and driver_id = auth.uid() and status = 'booked' for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if r.scheduled_at > now() + interval '60 minutes' then raise exception 'لم يحن وقت الرحلة بعد (تبدأ قبل موعدها بساعة كحد أقصى)'; end if;
  if exists (select 1 from rides where driver_id = auth.uid() and status in ('pending', 'arrived')) then raise exception 'عندك رحلة جارية الآن'; end if;
  update rides set status = 'pending', pending_at = now() where id = rid;
  update drivers set busy = true, available = false where id = auth.uid();
end $$;

-- =====================================================================
-- 7) دوال الإدارة
-- =====================================================================
-- كل بيانات السائقين بما فيها الهاتف (للإدارة فقط)
create or replace function admin_drivers() returns setof drivers
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  return query select * from drivers order by approved, name;
end $$;

create or replace function admin_approve(d uuid, ok boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update drivers set approved = ok, available = (available and ok) where id = d;
end $$;

drop function if exists admin_topup(uuid, numeric);
create or replace function admin_topup(d uuid, amt numeric, note text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  if amt is null or amt = 0 or abs(amt) > 100000 then raise exception 'المبلغ غير صحيح'; end if;
  insert into transactions(driver_id, amount, kind, note)
    values (d, amt, case when amt >= 0 then 'topup' else 'adjust' end, left(note, 120));
end $$;

drop function if exists admin_settings(numeric, numeric, numeric);
create or replace function admin_settings(b numeric, k numeric, p numeric, cm numeric, fm numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  if b is null or k is null or p is null or cm is null or fm is null
     or b < 0 or k < 0 or p < 0 or p > 100 or cm <= 0 or fm <= 0 then raise exception 'قيم التسعير غير صحيحة'; end if;
  update settings set base = b, per_km = k, pct = p, comfort_mult = cm, family_mult = fm;
end $$;

create or replace function admin_set_gender(d uuid, g text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  if g not in ('male', 'female') then raise exception 'تصنيف غير صحيح'; end if;
  update drivers set gender = g where id = d;
end $$;

create or replace function admin_set_sos(p text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update settings set sos_phone = left(coalesce(p, ''), 20);
end $$;

create or replace function admin_resolve_sos(i bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update sos_alerts set handled = true where id = i;
end $$;

-- رفع الحظر عن رقم زبون (مثال: select admin_clear_strikes('0910000000');)
create or replace function admin_clear_strikes(ph text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  delete from phone_strikes where phone = regexp_replace(coalesce(ph, ''), '\D', '', 'g');
end $$;

-- =====================================================================
-- 8) الإشعارات (Push): لا تُنشأ إلا إن لم تكن موجودة عندك من قبل
-- =====================================================================
do $$
begin
  if to_regclass('public.push_subs') is null then
    create table public.push_subs(
      id bigserial primary key,
      role text not null check (role in ('driver', 'customer', 'admin')),
      endpoint text not null unique,
      p256dh text not null, auth text not null,
      phone text, user_id uuid,
      created_at timestamptz not null default now());
    alter table public.push_subs enable row level security;
    revoke all on public.push_subs from anon, authenticated;
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'save_push') then
    execute $f$
      create function public.save_push(r text, ep text, k text, a text, ph text default null) returns void
      language plpgsql security definer set search_path = public as $b$
      begin
        if r not in ('driver', 'customer', 'admin') then raise exception 'بيانات غير صحيحة'; end if;
        if r = 'admin' and not is_admin() then raise exception 'للإدارة فقط'; end if;
        if r = 'driver' and auth.uid() is null then raise exception 'سجّل الدخول أولاً'; end if;
        if coalesce(ep, '') = '' or coalesce(k, '') = '' or coalesce(a, '') = '' then raise exception 'اشتراك غير صحيح'; end if;
        insert into push_subs(role, endpoint, p256dh, auth, phone, user_id)
          values (r, ep, k, a, nullif(regexp_replace(coalesce(ph, ''), '\D', '', 'g'), ''), auth.uid())
          on conflict (endpoint) do update
            set role = excluded.role, p256dh = excluded.p256dh, auth = excluded.auth,
                phone = excluded.phone, user_id = excluded.user_id;
      end $b$ $f$;
  end if;
end $$;

-- =====================================================================
-- 9) مخزن مستندات السائقين (خاص: السائق يرفع، والإدارة فقط تقرأ)
-- =====================================================================
insert into storage.buckets(id, name, public) values ('docs', 'docs', false)
  on conflict (id) do update set public = false;
do $$
begin
  update storage.buckets set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg', 'image/png'] where id = 'docs';
exception when others then
  raise notice 'تعذر ضبط حد حجم الملفات (غير مهم): %', sqlerrm;
end $$;
drop policy if exists docs_ins on storage.objects;
drop policy if exists docs_upd on storage.objects;
drop policy if exists docs_sel on storage.objects;
create policy docs_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy docs_upd on storage.objects for update to authenticated
  using (bucket_id = 'docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy docs_sel on storage.objects for select to authenticated
  using (bucket_id = 'docs' and ((storage.foldername(name))[1] = auth.uid()::text or is_admin()));

-- =====================================================================
-- 10) صلاحيات تنفيذ الدوال
-- =====================================================================
revoke execute on function
  _ip(), _hit(text, int, int), _check_booker(text, text),
  _quote(uuid, double precision, double precision, double precision, double precision),
  _refund(uuid, text), _free(uuid), _sweep()
  from public, anon, authenticated;

revoke execute on function
  list_drivers(), book_ride(uuid, text, text, double precision, double precision, double precision, double precision),
  book_later(uuid, text, text, double precision, double precision, double precision, double precision, timestamptz),
  ride_info(uuid), cancel_ride(uuid), rate_ride(uuid, int), my_sched(uuid[]), cancel_sched(uuid),
  send_sos(uuid, text, double precision, double precision), ride_live(uuid), sweep_now(),
  set_ride(uuid, text), driver_cancel(uuid, text), answer_sched(uuid, boolean), start_sched(uuid),
  is_admin(), admin_drivers(), admin_approve(uuid, boolean), admin_topup(uuid, numeric, text),
  admin_settings(numeric, numeric, numeric, numeric, numeric), admin_set_gender(uuid, text),
  admin_set_sos(text), admin_resolve_sos(bigint), admin_clear_strikes(text)
  from public, anon, authenticated;

grant execute on function
  list_drivers(), book_ride(uuid, text, text, double precision, double precision, double precision, double precision),
  book_later(uuid, text, text, double precision, double precision, double precision, double precision, timestamptz),
  ride_info(uuid), cancel_ride(uuid), rate_ride(uuid, int), my_sched(uuid[]), cancel_sched(uuid),
  send_sos(uuid, text, double precision, double precision), ride_live(uuid), sweep_now()
  to anon, authenticated;

grant execute on function
  set_ride(uuid, text), driver_cancel(uuid, text), answer_sched(uuid, boolean), start_sched(uuid),
  is_admin(), admin_drivers(), admin_approve(uuid, boolean), admin_topup(uuid, numeric, text),
  admin_settings(numeric, numeric, numeric, numeric, numeric), admin_set_gender(uuid, text),
  admin_set_sos(text), admin_resolve_sos(bigint), admin_clear_strikes(text)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'save_push') then
    execute 'grant execute on function public.save_push(text, text, text, text, text) to anon, authenticated';
  end if;
exception when undefined_function then
  raise notice 'save_push بتوقيع مختلف: راجع صلاحياتها يدوياً';
end $$;

commit;

-- =====================================================================
-- بعد التشغيل (مرة واحدة فقط، من SQL Editor):
-- 1) موافقة على سائق:  update drivers set approved = true where phone = '0910000000';
-- 2) شحن رصيد سائق:    insert into transactions(driver_id,amount,kind,note) select id, 50, 'topup', 'شحن' from drivers where phone = '0910000000';
-- 3) جعل حسابك أدمن:   insert into admins select id from auth.users where email = '0910000000@taxi.app';
-- =====================================================================
