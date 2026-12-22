create or replace function public.save_quick_topup_pricing(
  p_provider text,
  p_service_key text,
  p_cost_lbp numeric,
  p_sell_price_lbp numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare
  v_role text;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if p_provider not in ('Alfa','Touch') then raise exception 'الشركة غير صحيحة'; end if;
  if p_service_key not in ('dollars:2','dollars:3','months:1','months:3','months:12','cards:4.5','cards:7.5','cards:10','cards:15','cards:22.5','cards:77') then raise exception 'الخدمة غير معتمدة'; end if;
  if p_cost_lbp is null or p_cost_lbp < 0 then raise exception 'أدخل كلفة صحيحة'; end if;
  if p_sell_price_lbp is not null and p_sell_price_lbp <= 0 then raise exception 'سعر البيع يجب أن يكون أكبر من صفر أو اتركه فارغاً للسعر الافتراضي'; end if;
  select role into v_role from public.profiles where id=auth.uid() and active=true;
  if v_role is null or v_role='employee' or not private.has_permission('topups.create') then
    raise exception 'تعديل الأسعار متاح للمدير فقط';
  end if;
  insert into public.quick_topup_costs(provider,service_key,cost_lbp,sell_price_lbp,updated_by,updated_at)
  values(p_provider,p_service_key,p_cost_lbp,p_sell_price_lbp,auth.uid(),now())
  on conflict(provider,service_key) do update
    set cost_lbp=excluded.cost_lbp,
        sell_price_lbp=excluded.sell_price_lbp,
        updated_by=auth.uid(),
        updated_at=now();
  return jsonb_build_object('saved',true,'provider',p_provider,'service_key',p_service_key,'cost_lbp',p_cost_lbp,'sell_price_lbp',p_sell_price_lbp);
end;
$function$;

create or replace function public.get_quick_topup_sale_prices()
returns table(provider text, service_key text, sell_price_lbp numeric)
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not exists(select 1 from public.profiles where id=auth.uid() and active=true) then
    raise exception 'الحساب غير مفعّل';
  end if;
  if not private.has_permission('topups.create') then raise exception 'لا تملك صلاحية عرض أسعار التعبئة'; end if;
  return query
    select q.provider,q.service_key,q.sell_price_lbp
    from public.quick_topup_costs q
    where q.sell_price_lbp is not null and q.sell_price_lbp>0
    order by q.provider,q.service_key;
end;
$function$;

revoke all on function public.save_quick_topup_pricing(text,text,numeric,numeric) from public, anon;
grant execute on function public.save_quick_topup_pricing(text,text,numeric,numeric) to authenticated;
revoke all on function public.get_quick_topup_sale_prices() from public, anon;
grant execute on function public.get_quick_topup_sale_prices() to authenticated;

create or replace function public.create_quick_topup_sale(
  p_branch_id uuid,
  p_provider text,
  p_category text,
  p_amount numeric,
  p_months integer,
  p_exchange_rate numeric
)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare
  v_topup_id uuid;
  v_price numeric;
  v_sell_price_lbp numeric;
  v_duration text;
  v_service_key text;
  v_cost_lbp numeric;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not private.has_branch_access(p_branch_id) then raise exception 'لا تملك صلاحية الوصول إلى هذا الفرع'; end if;
  if not private.has_permission('topups.create') then raise exception 'لا تملك صلاحية تسجيل التشريج'; end if;
  if not exists(select 1 from public.daily_cash_registers r where r.branch_id=p_branch_id and r.register_date=(now() at time zone 'Asia/Beirut')::date) then
    raise exception 'سجّل افتتاح الجرور اليوم أولاً قبل البيع';
  end if;
  if p_provider not in ('Alfa','Touch') then raise exception 'الشركة غير صحيحة'; end if;
  if p_category='dollars' and p_amount in (2,3) and p_months is null then
    v_price:=p_amount*100000;
    v_duration:='dollar_'||p_amount::text;
    v_service_key:='dollars:'||p_amount::text;
  elsif p_category='months' and p_amount=0 and p_months in (1,3,12) then
    v_price:=p_months*300000;
    v_duration:=case when p_months=12 then '1_year' else p_months::text||'_months' end;
    v_service_key:='months:'||p_months::text;
  else
    raise exception 'خدمة التشريج غير معتمدة';
  end if;
  if p_exchange_rate is null or p_exchange_rate<=0 then raise exception 'سعر الصرف غير معتمد'; end if;
  select cost_lbp,sell_price_lbp into v_cost_lbp,v_sell_price_lbp
    from public.quick_topup_costs
    where provider=p_provider and service_key=v_service_key;
  if not found then raise exception 'المدير لم يحدد كلفة هالخدمة بعد'; end if;
  if v_sell_price_lbp is not null and v_sell_price_lbp>0 then
    v_price:=v_sell_price_lbp;
  end if;
  insert into public.topups(branch_id,provider,duration,card_amount_usd,cost_usd,created_by,category,phone_number,days_count,months_count,quantity,sell_price_usd,sell_currency,sell_price_lbp,paid_usd,paid_lbp,exchange_rate,cost_lbp)
  values(p_branch_id,p_provider,v_duration,coalesce(p_amount,0),0,auth.uid(),p_category,null,null,p_months,1,0,'LBP',v_price,0,v_price,p_exchange_rate,v_cost_lbp)
  returning id into v_topup_id;
  insert into public.cash_transactions(branch_id,direction,description,amount,currency,related_type,related_id,recorded_by)
  values(p_branch_id,'in','بيع تشريج '||p_provider||' — '||v_duration,v_price,'LBP','topup',v_topup_id,auth.uid());
  return jsonb_build_object('topup_id',v_topup_id,'amount_lbp',v_price,'cost_lbp',v_cost_lbp,'currency','LBP');
end;
$function$;
