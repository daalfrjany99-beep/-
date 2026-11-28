-- ======================================================
-- محفظة الزبون + وكلاء الشحن + الخصم التلقائي
-- شغّله مرة واحدة في Supabase SQL Editor بعد database.sql
-- (آمن لإعادة التشغيل، ولا يحذف بياناتك)
-- ======================================================
create table if not exists wallet_tx(
  id bigserial primary key,
  user_id uuid not null,
  amount numeric not null,
  kind text not null,
  ride_id uuid,
  agent_id uuid,
  note text,
  created_at timestamptz not null default now());
create index if not exists wallet_tx_user on wallet_tx(user_id);
create table if not exists agents(id uuid primary key);

alter table rides add column if not exists pay text not null default 'cash';
alter table rides add column if not exists cust_id uuid;
alter table rides add column if not exists wallet_state text;

alter table wallet_tx enable row level security;
alter table agents enable row level security;
revoke all on wallet_tx, agents from anon, authenticated;
grant select on wallet_tx to authenticated;
drop policy if exists wtx_sel on wallet_tx;
create policy wtx_sel on wallet_tx for select to authenticated
  using (user_id = auth.uid() or is_admin());

create or replace function wallet_balance() returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from wallet_tx where user_id = auth.uid() $$;

create or replace function is_agent() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from agents where id = auth.uid()) $$;

-- الوكيل يشحن محفظة زبون من رصيده كوكيل
create or replace function agent_topup(ph text, amt numeric) returns void
language plpgsql security definer set search_path = public, auth as $$
declare u uuid; ab numeric; p text := regexp_replace(coalesce(ph, ''), '\D', '', 'g');
begin
  if auth.uid() is null or not exists(select 1 from agents where id = auth.uid()) then
    raise exception 'للوكلاء فقط'; end if;
  if amt is null or amt < 1 or amt > 2000 or amt <> trunc(amt) then
    raise exception 'المبلغ غير صحيح (أرقام صحيحة من 1 إلى 2000)'; end if;
  select id into u from auth.users
    where email = p || '@taxi.app' and raw_user_meta_data->>'role' = 'customer';
  if u is null then raise exception 'لا يوجد حساب زبون بهذا الرقم'; end if;
  if u = auth.uid() then raise exception 'لا يمكنك شحن حسابك'; end if;
  perform pg_advisory_xact_lock(hashtext(auth.uid()::text));
  select coalesce(sum(amount), 0) into ab from wallet_tx where user_id = auth.uid();
  if ab < amt then raise exception 'رصيدك كوكيل غير كافٍ'; end if;
  insert into wallet_tx(user_id, amount, kind, agent_id) values (auth.uid(), -amt, 'agent_out', auth.uid());
  insert into wallet_tx(user_id, amount, kind, agent_id) values (u, amt, 'topup', auth.uid());
end $$;

-- حجز فوري بالدفع من المحفظة: تُحجز الأجرة فوراً
create or replace function book_ride_wallet(d uuid, n text, p text, la double precision, lo double precision, dla double precision, dlo double precision)
returns uuid language plpgsql security definer set search_path = public as $$
declare q record; bal numeric; r uuid; f numeric; u uuid := auth.uid();
begin
  if u is null then raise exception 'سجّل الدخول أولاً'; end if;
  perform pg_advisory_xact_lock(hashtext(u::text));
  select * into q from _quote(d, la, lo, dla, dlo);
  select coalesce(sum(amount), 0) into bal from wallet_tx where user_id = u;
  if bal < q.fare then raise exception 'رصيد المحفظة غير كافٍ'; end if;
  r := book_ride(d, n, p, la, lo, dla, dlo);
  if r is null then return null; end if;
  select fare into f from rides where id = r;
  update rides set pay = 'wallet', cust_id = u, wallet_state = 'held' where id = r;
  insert into wallet_tx(user_id, amount, kind, ride_id, note) values (u, -f, 'hold', r, 'حجز أجرة الرحلة');
  return r;
end $$;

-- الخصم/الإرجاع التلقائي عند تغيّر حالة الرحلة (يغطي كل مسارات الإلغاء)
create or replace function _ride_wallet() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.pay = 'wallet' and new.status is distinct from old.status then
    if new.status = 'done' then
      update rides set wallet_state = 'paid' where id = new.id and wallet_state = 'held';
      if found then
        insert into transactions(driver_id, amount, kind, ride_id, note)
          values (new.driver_id, new.fare, 'wallet_fare', new.id, 'أجرة مدفوعة من محفظة الزبون');
      end if;
    elsif new.status in ('cancelled', 'declined', 'expired', 'missed') then
      update rides set wallet_state = 'released' where id = new.id and wallet_state = 'held';
      if found then
        insert into wallet_tx(user_id, amount, kind, ride_id, note)
          values (new.cust_id, new.fare, 'release', new.id, 'إرجاع قيمة الرحلة');
      end if;
    end if;
  end if;
  return null;
end $$;
drop trigger if exists ride_wallet on rides;
create trigger ride_wallet after update of status on rides
  for each row execute function _ride_wallet();

revoke execute on function wallet_balance(), is_agent(), agent_topup(text, numeric),
  book_ride_wallet(uuid, text, text, double precision, double precision, double precision, double precision)
  from public, anon;
grant execute on function wallet_balance(), is_agent(), agent_topup(text, numeric),
  book_ride_wallet(uuid, text, text, double precision, double precision, double precision, double precision)
  to authenticated;

-- ===== أوامر الإدارة (شغّليها في SQL Editor عند الحاجة، بدّلي الرقم) =====
-- 1) جعل حساب زبون وكيلاً:
--    insert into agents select id from auth.users where email = '0910000000@taxi.app' on conflict do nothing;
-- 2) تحميل رصيد للوكيل (يدفع لك الوكيل هذا المبلغ مسبقاً):
--    insert into wallet_tx(user_id, amount, kind, note) select id, 500, 'agent_float', 'تحميل رصيد وكيل' from auth.users where email = '0910000000@taxi.app';
-- 3) دفع مستحقات سائق نقداً (يخصم من رصيده): استخدمي لوحة الإدارة > شحن رصيد بمبلغ سالب.
