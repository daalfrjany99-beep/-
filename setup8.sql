-- شغّل هذا الملف بعد setup7.sql (آمن لو شغّلته أكثر من مرة)
-- يضيف: الحجز المسبق (حتى 7 أيام) مع موافقة السائق

alter table rides add column if not exists scheduled_at timestamptz;
alter table rides add column if not exists reminded boolean not null default false;

-- الحجز الفوري: يُرفض لو عند السائق حجز مؤكد خلال 45 دقيقة
create or replace function book_ride(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare s settings; k numeric; m numeric; cc text; v_fare numeric; v_com numeric; bal numeric; r uuid;
begin
  select * into s from settings;
  if exists (select 1 from rides where driver_id = d and status = 'booked' and scheduled_at < now() + interval '45 minutes' and scheduled_at > now() - interval '60 minutes') then return null; end if;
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

-- طلب حجز مسبق (يحتاج موافقة السائق)
create or replace function book_later(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision, t timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare s settings; k numeric; m numeric; cc text; wf int; wt int; h numeric; ok boolean; v_fare numeric; v_com numeric; r uuid;
begin
  if t < now() + interval '30 minutes' then raise exception 'اختر وقتاً بعد 30 دقيقة على الأقل'; end if;
  if t > now() + interval '7 days' then raise exception 'الحجز المسبق حتى 7 أيام فقط'; end if;
  if length(coalesce(n,'')) < 2 or length(regexp_replace(coalesce(p,''),'\D','','g')) < 9 then raise exception 'اكتب اسمك ورقم هاتفك'; end if;
  select car_class, work_from, work_to into cc, wf, wt from drivers where id = d and approved;
  if not found then raise exception 'السائق غير متاح للحجز'; end if;
  h := extract(hour from t at time zone 'Africa/Tripoli') + extract(minute from t at time zone 'Africa/Tripoli') / 60;
  ok := case when wf < wt then h >= wf and h < wt else h >= wf or h < wt end;
  if not ok then raise exception 'هذا الوقت خارج ساعات عمل السائق'; end if;
  if exists (select 1 from rides where driver_id = d and status in ('sched','booked') and scheduled_at between t - interval '60 minutes' and t + interval '60 minutes') then
    raise exception 'السائق عنده حجز قريب من هذا الوقت، اختر وقتاً آخر'; end if;
  if (select count(*) from rides where cphone = left(p,20) and status in ('sched','booked')) >= 3 then raise exception 'لديك 3 حجوزات مسبقة قائمة بالفعل'; end if;
  select * into s from settings;
  m := case cc when 'comfort' then s.comfort_mult when 'family' then s.family_mult else 1 end;
  k := round((12742*asin(sqrt(power(sin(radians(dla-la)/2),2)+cos(radians(la))*cos(radians(dla))*power(sin(radians(dlo-lo)/2),2)))*1.3)::numeric,1);
  v_fare := round((s.base + s.per_km*k) * m, 1);
  v_com := round(v_fare*s.pct/100, 2);
  insert into rides(driver_id,cname,cphone,clat,clng,dlat,dlng,dist_km,fare,commission,status,scheduled_at)
    values (d, left(n,60), left(p,20), la, lo, dla, dlo, k, v_fare, v_com, 'sched', t) returning id into r;
  return r;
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
  select coalesce(sum(amount),0) into bal from transactions where driver_id = auth.uid();
  if bal < r.commission then raise exception 'رصيدك لا يكفي لقبول الحجز، اشحن رصيدك'; end if;
  insert into transactions(driver_id,amount,kind,note) values (auth.uid(), -r.commission, 'commission', 'حجز مسبق');
  update rides set status = 'booked' where id = rid;
end $$;

-- السائق يبدأ الرحلة المجدولة (قبل موعدها بساعة كحد أقصى)
create or replace function start_sched(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides;
begin
  select * into r from rides where id = rid and driver_id = auth.uid() and status = 'booked' for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if r.scheduled_at > now() + interval '60 minutes' then raise exception 'لم يحن وقت الرحلة بعد (تبدأ قبل موعدها بساعة كحد أقصى)'; end if;
  if exists (select 1 from rides where driver_id = auth.uid() and status in ('pending','arrived')) then raise exception 'عندك رحلة جارية الآن'; end if;
  update rides set status = 'pending' where id = rid;
  update drivers set busy = true, available = false where id = auth.uid();
end $$;

-- إلغاء حجز مسبق: الزبون (قبل الموعد بساعة) أو السائق. إن كانت العمولة خُصمت تُرجَع للسائق
create or replace function cancel_sched(rid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r rides; mine boolean;
begin
  select * into r from rides where id = rid and status in ('sched','booked') for update;
  if not found then raise exception 'لا يمكن إلغاء هذا الحجز'; end if;
  mine := (auth.uid() is not null and auth.uid() = r.driver_id);
  if not mine and r.status = 'booked' and r.scheduled_at < now() + interval '60 minutes' then
    raise exception 'الإلغاء متاح قبل الموعد بساعة على الأقل، تواصل مع السائق'; end if;
  update rides set status = 'cancelled' where id = rid;
  if r.status = 'booked' then
    insert into transactions(driver_id,amount,kind,note) values (r.driver_id, r.commission, 'refund', 'إلغاء حجز مسبق');
  end if;
end $$;

-- حجوزات الزبون (بروابطه السرية المحفوظة في جهازه)
create or replace function my_sched(ids uuid[])
returns table(id uuid, status text, fare numeric, scheduled_at timestamptz, did uuid, dname text, car text, plate text, dphone text,
              clat double precision, clng double precision, dlat double precision, dlng double precision)
language sql security definer stable set search_path = public as $$
  select r.id, r.status, r.fare, r.scheduled_at, d.id, d.name, d.car, d.plate,
         case when r.status in ('booked','pending','arrived') then d.phone end,
         r.clat::double precision, r.clng::double precision, r.dlat::double precision, r.dlng::double precision
  from rides r join drivers d on d.id = r.driver_id
  where r.id = any(ids[1:20]) and r.scheduled_at is not null order by r.scheduled_at $$;

-- قائمة السائقين مع موعد أقرب حجز مؤكد
drop function if exists list_drivers();
create function list_drivers()
returns table(id uuid, name text, car text, plate text, gender text, car_class text,
              rating_sum int, rating_cnt int, rides_done int, work_from smallint, work_to smallint,
              busy boolean, online boolean, lat double precision, lng double precision, next_booked timestamptz)
language sql security definer stable set search_path = public as $$
  select d.id, d.name, d.car, d.plate, d.gender, d.car_class,
         d.rating_sum, d.rating_cnt, d.rides_done, d.work_from, d.work_to, d.busy,
         (d.available and d.updated_at > now() - interval '2 minutes') as online,
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes') then d.lat::double precision end,
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes') then d.lng::double precision end,
         (select min(r.scheduled_at) from rides r where r.driver_id = d.id and r.status = 'booked' and r.scheduled_at > now() - interval '30 minutes')
  from drivers d where d.approved order by d.name $$;

grant execute on function book_ride(uuid,text,text,double precision,double precision,double precision,double precision) to anon, authenticated;
grant execute on function book_later(uuid,text,text,double precision,double precision,double precision,double precision,timestamptz) to anon, authenticated;
grant execute on function cancel_sched(uuid), my_sched(uuid[]), list_drivers() to anon, authenticated;
grant execute on function answer_sched(uuid,boolean), start_sched(uuid) to authenticated;
