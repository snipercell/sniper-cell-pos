create or replace function public.add_product_units(
  p_branch_id uuid,
  p_product_id uuid,
  p_units jsonb
)
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_count integer;
  v_product record;
  v_row jsonb;
  v_imei1 text;
  v_imei2 text;
  v_all_ids text[] := array[]::text[];
  v_inserted integer := 0;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول أولاً';
  end if;
  if not private.has_branch_access(p_branch_id) then
    raise exception 'ما عندك صلاحية الوصول لهالفرع';
  end if;
  if not (private.has_permission('products.manage') or private.has_permission('purchases.create')) then
    raise exception 'ما عندك صلاحية لإضافة أرقام IMEI';
  end if;
  if jsonb_typeof(p_units) <> 'array' or jsonb_array_length(p_units) = 0 then
    raise exception 'أدخل رقم IMEI 1 واحداً على الأقل';
  end if;

  select id, tracking_type into v_product
  from public.products
  where id = p_product_id and active = true;
  if not found then
    raise exception 'الصنف غير موجود أو غير نشط';
  end if;
  if v_product.tracking_type not in ('imei','serial') then
    raise exception 'فعّل تتبّع IMEI للصنف أولاً';
  end if;

  v_count := jsonb_array_length(p_units);
  for v_row in select value from jsonb_array_elements(p_units)
  loop
    v_imei1 := nullif(btrim(v_row->>'imei1'), '');
    v_imei2 := nullif(btrim(v_row->>'imei2'), '');
    if v_imei1 is null or length(v_imei1) < 3 or length(v_imei1) > 120 then
      raise exception 'IMEI 1 مطلوب لكل جهاز ويجب أن يكون بين 3 و120 خانة';
    end if;
    if v_imei2 is not null and (length(v_imei2) < 3 or length(v_imei2) > 120) then
      raise exception 'IMEI 2 غير صالح';
    end if;
    if lower(v_imei1) = lower(coalesce(v_imei2, '')) then
      raise exception 'IMEI 1 وIMEI 2 لا يمكن أن يكونا متطابقين';
    end if;
    if lower(v_imei1) = any(v_all_ids) or (v_imei2 is not null and lower(v_imei2) = any(v_all_ids)) then
      raise exception 'يوجد رقم IMEI مكرر ضمن الأجهزة المدخلة';
    end if;
    v_all_ids := array_append(v_all_ids, lower(v_imei1));
    if v_imei2 is not null then
      v_all_ids := array_append(v_all_ids, lower(v_imei2));
    end if;
  end loop;

  if exists (
    select 1 from public.product_units u
    where lower(btrim(u.identifier)) = any(v_all_ids)
       or (u.imei2 is not null and lower(btrim(u.imei2)) = any(v_all_ids))
  ) then
    raise exception 'أحد أرقام IMEI مسجّل مسبقاً';
  end if;

  for v_row in select value from jsonb_array_elements(p_units)
  loop
    insert into public.product_units (
      branch_id, product_id, identifier_type, identifier, imei2,
      status, specifications, condition_status, repair_notes
    ) values (
      p_branch_id, p_product_id, v_product.tracking_type,
      btrim(v_row->>'imei1'), nullif(btrim(v_row->>'imei2'), ''),
      'available',
      nullif(btrim(v_row->>'specifications'), ''),
      case when v_row->>'condition_status' = 'used' then 'used' else 'new' end,
      nullif(btrim(v_row->>'repair_notes'), '')
    );
    v_inserted := v_inserted + 1;
  end loop;
  return v_inserted;
end;
$$;

revoke all on function public.add_product_units(uuid, uuid, jsonb) from public;
grant execute on function public.add_product_units(uuid, uuid, jsonb) to authenticated;