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
  if not (private.has_permission('topups.create') or private.has_permission('cash.create') or private.has_permission('sales.create')) then raise exception 'لا تملك صلاحية تسجيل افتتاح الجرور'; end if;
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
  if not (private.has_permission('topups.create') or private.has_permission('cash.create') or private.has_permission('sales.create')) then raise exception 'لا تملك صلاحية تسجيل افتتاح الجرور'; end if;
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
