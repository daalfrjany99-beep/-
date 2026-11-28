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
