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
