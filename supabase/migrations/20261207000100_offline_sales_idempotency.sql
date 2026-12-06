alter table public.sales
  add column if not exists client_request_id uuid;

create unique index if not exists sales_client_request_id_unique
  on public.sales (client_request_id)
  where client_request_id is not null;

create or replace function public.create_pos_sale_allow_balance_offline(
  p_client_request_id uuid,
  p_branch_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_items jsonb,
  p_payments jsonb,
  p_exchange_rate numeric
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_existing_id uuid;
  v_existing_branch uuid;
  v_existing_user uuid;
  v_invoice_no text;
  v_total numeric(12,2);
  v_rate numeric(16,4);
  v_paid numeric(16,2);
  v_result jsonb;
begin
  if auth.uid() is null
     or not private.has_permission('sales.create')
     or not private.has_branch_access(p_branch_id) then
    raise exception 'غير مصرح بإنشاء فاتورة لهذا الفرع';
  end if;

  if p_client_request_id is null then
    raise exception 'مرجع عملية البيع غير صالح';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_client_request_id::text, 0)
  );

  select s.id, s.branch_id, s.created_by, s.invoice_no, s.total_usd, s.exchange_rate
    into v_existing_id, v_existing_branch, v_existing_user, v_invoice_no, v_total, v_rate
  from public.sales s
  where s.client_request_id = p_client_request_id;

  if found then
    if v_existing_branch <> p_branch_id or v_existing_user <> auth.uid() then
      raise exception 'مرجع عملية البيع مستخدم مسبقاً';
    end if;

    select coalesce(sum(
      case when sp.currency = 'USD' then sp.amount
           when sp.currency = 'LBP' then sp.amount / nullif(v_rate, 0)
           else 0 end
    ), 0)
    into v_paid
    from public.sale_payments sp
    where sp.sale_id = v_existing_id;

    return jsonb_build_object(
      'sale_id', v_existing_id,
      'invoice_no', v_invoice_no,
      'total_usd', v_total,
      'paid_usd_equivalent', v_paid,
      'change_usd_equivalent', greatest(v_paid - v_total, 0),
      'due_usd', greatest(v_total - v_paid, 0),
      'already_synced', true
    );
  end if;

  v_result := public.create_pos_sale_allow_balance(
    p_branch_id,
    p_customer_name,
    p_customer_phone,
    p_items,
    p_payments,
    p_exchange_rate
  );

  update public.sales
     set client_request_id = p_client_request_id
   where id = (v_result->>'sale_id')::uuid
     and branch_id = p_branch_id
     and created_by = auth.uid();

  if not found then
    raise exception 'تعذّر ربط مرجع البيع بالفاتورة';
  end if;

  return v_result || jsonb_build_object('already_synced', false);
end;
$function$;

revoke all on function public.create_pos_sale_allow_balance_offline(uuid, uuid, text, text, jsonb, jsonb, numeric) from public;
revoke all on function public.create_pos_sale_allow_balance_offline(uuid, uuid, text, text, jsonb, jsonb, numeric) from anon;
grant execute on function public.create_pos_sale_allow_balance_offline(uuid, uuid, text, text, jsonb, jsonb, numeric) to authenticated;
