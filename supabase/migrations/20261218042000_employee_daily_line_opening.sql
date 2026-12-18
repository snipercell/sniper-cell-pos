alter table public.daily_cash_registers
  add column if not exists opening_alfa_usd numeric not null default 0,
  add column if not exists opening_alfa_expiry date,
  add column if not exists opening_touch_usd numeric not null default 0,
  add column if not exists opening_touch_expiry date;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='daily_cash_registers_opening_alfa_usd_nonnegative') then
    alter table public.daily_cash_registers add constraint daily_cash_registers_opening_alfa_usd_nonnegative check (opening_alfa_usd >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='daily_cash_registers_opening_touch_usd_nonnegative') then
    alter table public.daily_cash_registers add constraint daily_cash_registers_opening_touch_usd_nonnegative check (opening_touch_usd >= 0);
  end if;
end $$;

create or replace function public.save_daily_cash_opening_with_lines(
  p_branch_id uuid,
  p_register_date date,
  p_opening_usd numeric,
  p_opening_lbp numeric,
  p_opening_topup_lbp numeric,
  p_opening_alfa_usd numeric,
  p_opening_alfa_expiry date,
  p_opening_touch_usd numeric,
  p_opening_touch_expiry date
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not private.has_branch_access(p_branch_id) then raise exception 'لا تملك صلاحية الوصول إلى هذا الفرع'; end if;
  if not (private.has_permission('topups.create') or private.has_permission('cash.create') or private.has_permission('sales.create') or private.has_permission('maintenance.create') or private.has_permission('maintenance.view') or private.has_permission('maintenance.manage')) then raise exception 'لا تملك صلاحية تسجيل افتتاح الجرور'; end if;
  if p_register_date is distinct from (now() at time zone 'Asia/Beirut')::date then raise exception 'يمكن تسجيل افتتاح اليوم الحالي فقط'; end if;
  if coalesce(p_opening_usd,-1)<0 or coalesce(p_opening_lbp,-1)<0 or coalesce(p_opening_topup_lbp,-1)<0
     or coalesce(p_opening_alfa_usd,-1)<0 or coalesce(p_opening_touch_usd,-1)<0 then
    raise exception 'الأرصدة يجب أن تكون أرقاماً صحيحة وغير سالبة';
  end if;
  if p_opening_alfa_expiry is null or p_opening_touch_expiry is null then
    raise exception 'يجب تحديد تاريخ صلاحية خطّي Alfa وTouch';
  end if;
  insert into public.daily_cash_registers(
    branch_id,register_date,opening_usd,opening_lbp,opening_topup_usd,opening_topup_lbp,
    opening_alfa_usd,opening_alfa_expiry,opening_touch_usd,opening_touch_expiry,created_by,updated_by
  ) values (
    p_branch_id,p_register_date,p_opening_usd,p_opening_lbp,0,p_opening_topup_lbp,
    p_opening_alfa_usd,p_opening_alfa_expiry,p_opening_touch_usd,p_opening_touch_expiry,auth.uid(),auth.uid()
  ) returning id into v_id;
  return jsonb_build_object('id',v_id,'register_date',p_register_date,'saved',true);
exception when unique_violation then
  raise exception 'تم تسجيل افتتاح الجرور لهذا اليوم مسبقاً. راجع المدير إذا بدك تعديل.';
end;
$function$;

create or replace function public.save_daily_line_opening(
  p_branch_id uuid,
  p_register_date date,
  p_opening_alfa_usd numeric,
  p_opening_alfa_expiry date,
  p_opening_touch_usd numeric,
  p_opening_touch_expiry date
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not private.has_branch_access(p_branch_id) then raise exception 'لا تملك صلاحية الوصول إلى هذا الفرع'; end if;
  if not (private.has_permission('topups.create') or private.has_permission('cash.create') or private.has_permission('sales.create') or private.has_permission('maintenance.create') or private.has_permission('maintenance.view') or private.has_permission('maintenance.manage')) then raise exception 'لا تملك صلاحية تسجيل افتتاح الجرور'; end if;
  if p_register_date is distinct from (now() at time zone 'Asia/Beirut')::date then raise exception 'يمكن تسجيل افتتاح اليوم الحالي فقط'; end if;
  if coalesce(p_opening_alfa_usd,-1)<0 or coalesce(p_opening_touch_usd,-1)<0 then
    raise exception 'أرصدة الخطوط يجب أن تكون أرقاماً صحيحة وغير سالبة';
  end if;
  if p_opening_alfa_expiry is null or p_opening_touch_expiry is null then
    raise exception 'يجب تحديد تاريخ صلاحية خطّي Alfa وTouch';
  end if;
  update public.daily_cash_registers
     set opening_alfa_usd=p_opening_alfa_usd,
         opening_alfa_expiry=p_opening_alfa_expiry,
         opening_touch_usd=p_opening_touch_usd,
         opening_touch_expiry=p_opening_touch_expiry,
         updated_by=auth.uid(),updated_at=now()
   where branch_id=p_branch_id and register_date=p_register_date
     and opening_alfa_expiry is null and opening_touch_expiry is null
   returning id into v_id;
  if v_id is null then raise exception 'تعذّر حفظ أرصدة الخطوط: الافتتاح غير موجود أو تم تسجيل أرصدة الخطوط مسبقاً'; end if;
  return jsonb_build_object('id',v_id,'register_date',p_register_date,'saved',true);
end;
$function$;

revoke all on function public.save_daily_cash_opening_with_lines(uuid,date,numeric,numeric,numeric,numeric,date,numeric,date) from public;
revoke all on function public.save_daily_line_opening(uuid,date,numeric,date,numeric,date) from public;
grant execute on function public.save_daily_cash_opening_with_lines(uuid,date,numeric,numeric,numeric,numeric,date,numeric,date) to authenticated;
grant execute on function public.save_daily_line_opening(uuid,date,numeric,date,numeric,date) to authenticated;



create or replace function public.get_daily_cash_opening(p_branch_id uuid,p_register_date date)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare v_row public.daily_cash_registers%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if not private.has_branch_access(p_branch_id) then raise exception 'لا تملك صلاحية الوصول إلى هذا الفرع'; end if;
 if not (private.has_permission('topups.create') or private.has_permission('cash.create') or private.has_permission('sales.create') or private.has_permission('maintenance.create') or private.has_permission('maintenance.view') or private.has_permission('maintenance.manage') or private.has_permission('reports.view')) then
  raise exception 'لا تملك صلاحية عرض افتتاح الجرور';
 end if;
 select * into v_row from public.daily_cash_registers where branch_id=p_branch_id and register_date=p_register_date;
 if not found then return null; end if;
 return to_jsonb(v_row);
end;
$function$;

revoke all on function public.get_daily_cash_opening(uuid,date) from public;
grant execute on function public.get_daily_cash_opening(uuid,date) to authenticated;

alter table public.quick_topup_costs
  add column if not exists sell_price_lbp numeric;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='quick_topup_costs_sell_price_lbp_nonnegative') then
    alter table public.quick_topup_costs add constraint quick_topup_costs_sell_price_lbp_nonnegative check (sell_price_lbp is null or sell_price_lbp > 0);
  end if;
end $$;


insert into public.quick_topup_costs(provider,service_key,cost_lbp,sell_price_lbp)
select p.provider,p.service_key,0,p.sell_price_lbp
from (values
 ('Alfa','dollars:2',200000::numeric),('Alfa','dollars:3',300000::numeric),
 ('Alfa','months:1',300000::numeric),('Alfa','months:3',900000::numeric),('Alfa','months:12',3600000::numeric),
 ('Touch','dollars:2',200000::numeric),('Touch','dollars:3',300000::numeric),
 ('Touch','months:1',300000::numeric),('Touch','months:3',900000::numeric),('Touch','months:12',3600000::numeric)
) as p(provider,service_key,sell_price_lbp)
on conflict(provider,service_key) do update
set sell_price_lbp=coalesce(public.quick_topup_costs.sell_price_lbp,excluded.sell_price_lbp),
    updated_at=now();

create or replace function public.save_quick_topup_price(
  p_provider text,
  p_service_key text,
  p_sell_price_lbp numeric
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare v_role text;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if p_provider not in ('Alfa','Touch') then raise exception 'الشركة غير صحيحة'; end if;
  if p_service_key not in ('dollars:2','dollars:3','months:1','months:3','months:12') then raise exception 'الخدمة غير معتمدة'; end if;
  if p_sell_price_lbp is null or p_sell_price_lbp<=0 then raise exception 'أدخل سعر بيع صحيحاً وأكبر من صفر'; end if;
  select role into v_role from public.profiles where id=auth.uid() and active=true;
  if v_role is null or v_role='employee' or not private.has_permission('topups.create') then
    raise exception 'تعديل أسعار التعبئة متاح للمدير فقط';
  end if;
  insert into public.quick_topup_costs(provider,service_key,cost_lbp,sell_price_lbp,updated_by,updated_at)
  values(p_provider,p_service_key,0,p_sell_price_lbp,auth.uid(),now())
  on conflict(provider,service_key) do update
    set sell_price_lbp=excluded.sell_price_lbp,updated_by=auth.uid(),updated_at=now();
  return jsonb_build_object('saved',true,'provider',p_provider,'service_key',p_service_key,'sell_price_lbp',p_sell_price_lbp);
end;
$function$;

create or replace function public.get_quick_topup_prices()
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not private.has_permission('topups.create') then raise exception 'لا تملك صلاحية عرض أسعار التعبئة'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('provider',provider,'service_key',service_key,'sell_price_lbp',sell_price_lbp))
    from public.quick_topup_costs
    where sell_price_lbp is not null and service_key in ('dollars:2','dollars:3','months:1','months:3','months:12')
  ),'[]'::jsonb);
end;
$function$;

create or replace function public.create_quick_topup_sale(
 p_branch_id uuid,p_provider text,p_category text,p_amount numeric,p_months integer,p_exchange_rate numeric
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $function$
declare v_topup_id uuid; v_price numeric; v_duration text; v_service_key text; v_cost_lbp numeric;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if not private.has_branch_access(p_branch_id) then raise exception 'لا تملك صلاحية الوصول إلى هذا الفرع'; end if;
 if not private.has_permission('topups.create') then raise exception 'لا تملك صلاحية تسجيل التشريج'; end if;
 if not exists(select 1 from public.daily_cash_registers r where r.branch_id=p_branch_id and r.register_date=(now() at time zone 'Asia/Beirut')::date) then
  raise exception 'سجّل افتتاح الجرور اليوم أولاً قبل البيع';
 end if;
 if p_provider not in ('Alfa','Touch') then raise exception 'الشركة غير صحيحة'; end if;
 if p_category='dollars' and p_amount in (2,3) and p_months is null then
   v_duration:='dollar_'||p_amount::text; v_service_key:='dollars:'||p_amount::text;
 elsif p_category='months' and p_amount=0 and p_months in (1,3,12) then
   v_duration:=case when p_months=12 then '1_year' else p_months::text||'_months' end;
   v_service_key:='months:'||p_months::text;
 else raise exception 'خدمة التشريج غير معتمدة'; end if;
 if p_exchange_rate is null or p_exchange_rate<=0 then raise exception 'سعر الصرف غير معتمد'; end if;
 select sell_price_lbp,cost_lbp into v_price,v_cost_lbp
 from public.quick_topup_costs where provider=p_provider and service_key=v_service_key;
 if not found or v_price is null or v_price<=0 then raise exception 'المدير لم يحدد سعر بيع هالخدمة بعد'; end if;
 if v_cost_lbp is null then raise exception 'المدير لم يحدد كلفة هالخدمة بعد'; end if;
 insert into public.topups(branch_id,provider,duration,card_amount_usd,cost_usd,created_by,category,phone_number,days_count,months_count,quantity,sell_price_usd,sell_currency,sell_price_lbp,paid_usd,paid_lbp,exchange_rate,cost_lbp)
 values(p_branch_id,p_provider,v_duration,coalesce(p_amount,0),0,auth.uid(),p_category,null,null,p_months,1,0,'LBP',v_price,0,v_price,p_exchange_rate,v_cost_lbp)
 returning id into v_topup_id;
 insert into public.cash_transactions(branch_id,direction,description,amount,currency,related_type,related_id,recorded_by)
 values(p_branch_id,'in','بيع تشريج '||p_provider||' — '||v_duration,v_price,'LBP','topup',v_topup_id,auth.uid());
 return jsonb_build_object('topup_id',v_topup_id,'amount_lbp',v_price,'cost_lbp',v_cost_lbp,'currency','LBP');
end;
$function$;

revoke all on function public.save_quick_topup_price(text,text,numeric) from public;
revoke all on function public.get_quick_topup_prices() from public;
grant execute on function public.save_quick_topup_price(text,text,numeric) to authenticated;
grant execute on function public.get_quick_topup_prices() to authenticated;
