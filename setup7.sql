-- شغّل هذا الملف بعد setup6.sql (آمن لو شغّلته أكثر من مرة)
-- يضيف: وقت عمل السائق (من ساعة إلى ساعة) + عرض كل السائقين للزبائن مع حالتهم

alter table drivers add column if not exists work_from smallint not null default 8 check (work_from between 0 and 23);
alter table drivers add column if not exists work_to   smallint not null default 22 check (work_to between 1 and 24);
grant insert(work_from, work_to) on drivers to authenticated;
grant update(work_from, work_to) on drivers to authenticated;

-- قائمة كل السائقين المعتمدين (بيانات عامة فقط، بدون هاتف أو مستندات)
-- online = متصل وأرسل موقعه خلال آخر دقيقتين. الموقع لا يظهر إلا للمتصل أو من هو في رحلة.
create or replace function list_drivers()
returns table(id uuid, name text, car text, plate text, gender text, car_class text,
              rating_sum int, rating_cnt int, rides_done int, work_from smallint, work_to smallint,
              busy boolean, online boolean, lat double precision, lng double precision)
language sql security definer stable set search_path = public as $$
  select d.id, d.name, d.car, d.plate, d.gender, d.car_class,
         d.rating_sum, d.rating_cnt, d.rides_done, d.work_from, d.work_to, d.busy,
         (d.available and d.updated_at > now() - interval '2 minutes') as online,
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes') then d.lat::double precision end,
         case when d.busy or (d.available and d.updated_at > now() - interval '2 minutes') then d.lng::double precision end
  from drivers d where d.approved order by d.name $$;
grant execute on function list_drivers() to anon, authenticated;
