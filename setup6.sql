-- شغّل هذا الملف بعد setup5.sql (آمن لو شغّلته أكثر من مرة)
-- يضيف: زر الطوارئ SOS، رقم الطوارئ، ومشاركة الرحلة المباشرة

alter table settings add column if not exists sos_phone text not null default '';

create table if not exists sos_alerts(
  id bigserial primary key,
  ride_id uuid references rides on delete set null,
  who text not null check (who in ('customer','driver')),
  lat double precision, lng double precision,
  handled boolean not null default false,
  created_at timestamptz not null default now());
alter table sos_alerts enable row level security;
revoke all on sos_alerts from anon, authenticated;
grant select on sos_alerts to authenticated;
drop policy if exists sos_adm on sos_alerts;
create policy sos_adm on sos_alerts for select to authenticated using (is_admin());

create or replace function send_sos(rid uuid, w text, la double precision, lo double precision) returns void
language plpgsql security definer set search_path = public as $$
begin
  if w not in ('customer','driver') then raise exception 'بيانات غير صحيحة'; end if;
  if not exists (select 1 from rides where id = rid and status in ('pending','arrived')) then raise exception 'لا توجد رحلة جارية'; end if;
  if exists (select 1 from sos_alerts where ride_id = rid and who = w and created_at > now() - interval '1 minute') then return; end if;
  insert into sos_alerts(ride_id, who, lat, lng) values (rid, w, la, lo);
end $$;

create or replace function admin_resolve_sos(i bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update sos_alerts set handled = true where id = i;
end $$;

create or replace function admin_set_sos(p text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'للإدارة فقط'; end if;
  update settings set sos_phone = left(coalesce(p,''), 20);
end $$;

-- صفحة متابعة الرحلة للأهل (برابط سري، بدون رقم هاتف السائق)
create or replace function ride_live(rid uuid)
returns table(status text, dname text, car text, plate text, lat double precision, lng double precision,
              clat double precision, clng double precision, dlat double precision, dlng double precision, upd timestamptz)
language sql security definer stable set search_path = public as $$
  select r.status, d.name, d.car, d.plate, d.lat::double precision, d.lng::double precision,
         r.clat::double precision, r.clng::double precision, r.dlat::double precision, r.dlng::double precision, d.updated_at
  from rides r join drivers d on d.id = r.driver_id
  where r.id = rid and r.created_at > now() - interval '1 day' $$;

grant execute on function send_sos(uuid,text,double precision,double precision), ride_live(uuid) to anon, authenticated;
grant execute on function admin_resolve_sos(bigint), admin_set_sos(text) to authenticated;
