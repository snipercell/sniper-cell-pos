-- Ensure every recorded sale payment is reflected in the shared cashbox.
-- One cash transaction is created per sale_payments row, preserving its currency and amount.

create or replace function public.capture_sale_payment_in_cash()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_invoice_no text;
  v_recorded_by uuid;
begin
  select s.branch_id, s.invoice_no, s.created_by
    into v_branch_id, v_invoice_no, v_recorded_by
  from public.sales s
  where s.id = new.sale_id;

  if v_branch_id is null then
    raise exception 'تعذّر ربط دفعة البيع بفاتورتها';
  end if;

  insert into public.cash_transactions
    (branch_id, direction, description, amount, currency, related_type, related_id, recorded_by)
  values
    (v_branch_id, 'in', 'دفعة فاتورة بيع ' || coalesce(v_invoice_no, ''),
     new.amount, new.currency, 'sale_payment', new.id, v_recorded_by);

  return new;
end;
$$;

drop trigger if exists capture_sale_payment_in_cash on public.sale_payments;
create trigger capture_sale_payment_in_cash
after insert on public.sale_payments
for each row execute function public.capture_sale_payment_in_cash();

-- Repair the payment already recorded for invoice INV-000017.
insert into public.cash_transactions
  (branch_id, direction, description, amount, currency, related_type, related_id, recorded_by, created_at)
select s.branch_id, 'in', 'دفعة فاتورة بيع ' || coalesce(s.invoice_no, ''),
       sp.amount, sp.currency, 'sale_payment', sp.id, s.created_by, sp.created_at
from public.sale_payments sp
join public.sales s on s.id = sp.sale_id
where s.id = '16f501c6-64f0-4ca6-8508-a552fd23b1d2'
  and not exists (
    select 1 from public.cash_transactions ct
    where ct.related_type = 'sale_payment' and ct.related_id = sp.id
  );
