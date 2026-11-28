create table drivers(
  id uuid primary key references auth.users on delete cascade,
  name text not null, phone text not null, car text not null,
  approved boolean not null default false,
  available boolean not null default false,
  busy boolean not null default false,
  lat double precision, lng double precision,
  updated_at timestamptz not null default now());
create table rides(
  id uuid primary key default gen_random_uuid(),
  driver_id uuid references drivers,
  cname text, cphone text, clat double precision, clng double precision,
  status text not null default 'pending', fare numeric,
  created_at timestamptz not null default now());
create table transactions(
  id bigserial primary key,
  driver_id uuid not null references drivers,
  amount numeric not null, kind text not null,
  created_at timestamptz not null default now());

alter table drivers enable row level security;
alter table rides enable row level security;
alter table transactions enable row level security;
revoke all on drivers, rides, transactions from anon, authenticated;
grant select on drivers to anon, authenticated;
grant insert(id,name,phone,car) on drivers to authenticated;
grant update(name,phone,car,available,lat,lng,updated_at) on drivers to authenticated;
grant select on rides, transactions to authenticated;

create policy d_sel on drivers for select using ((approved and (available or busy)) or id = auth.uid());
create policy d_ins on drivers for insert to authenticated with check (id = auth.uid());
create policy d_upd on drivers for update to authenticated using (id = auth.uid())
  with check (id = auth.uid() and (not available or
    (select coalesce(sum(amount),0) from transactions where driver_id = auth.uid()) > 0));
create policy r_sel on rides for select to authenticated using (driver_id = auth.uid());
create policy t_sel on transactions for select to authenticated using (driver_id = auth.uid());

create function book_ride(d uuid, n text, p text, la double precision, lo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare r uuid;
begin
  update drivers set available = false, busy = true where id = d and approved and available;
  if not found then return null; end if;
  insert into rides(driver_id,cname,cphone,clat,clng) values (d, left(n,60), left(p,20), la, lo) returning id into r;
  return r;
end $$;

create function ride_info(rid uuid) returns table(status text, fare numeric)
language sql security definer set search_path = public as $$
  select r.status, r.fare from rides r where r.id = rid $$;

-- العمولة 10% تتخصم من رصيد السواق تلقائياً عند انتهاء الرحلة
create function set_ride(rid uuid, st text, f numeric default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if st not in ('arrived','done','cancelled') then raise exception 'حالة غير صحيحة'; end if;
  if st = 'done' and (f is null or f <= 0) then raise exception 'الأجرة مطلوبة'; end if;
  update rides set status = st, fare = case when st = 'done' then f else fare end
    where id = rid and driver_id = auth.uid() and status in ('pending','arrived');
  if not found then raise exception 'غير مسموح'; end if;
  if st = 'done' then
    insert into transactions(driver_id,amount,kind) values (auth.uid(), -round(f*0.10,2), 'commission');
  end if;
  if st in ('done','cancelled') then update drivers set busy = false where id = auth.uid(); end if;
end $$;

grant execute on function book_ride(uuid,text,text,double precision,double precision), ride_info(uuid) to anon, authenticated;
grant execute on function set_ride(uuid,text,numeric) to authenticated;

-- الإدارة (من SQL Editor):
-- موافقة على سواق:  update drivers set approved = true where phone = '0910000000';
-- شحن رصيد سواق:    insert into transactions(driver_id,amount,kind) select id, 50, 'topup' from drivers where phone = '0910000000';
