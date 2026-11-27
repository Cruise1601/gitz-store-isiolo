-- Apply after supabase-order-numbering-migration.sql.

create or replace function public.create_order_with_items(
  p_customer_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_city text,
  p_postal text,
  p_total numeric,
  p_items jsonb
)
returns table (
  order_id uuid,
  order_reference text,
  receipt_number text,
  created_at timestamptz,
  payment_status text
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  created_order public.orders%rowtype;
begin
  if p_items is null or pg_catalog.jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Order items must be provided as an array.';
  end if;

  if pg_catalog.jsonb_array_length(p_items) = 0 then
    raise exception 'At least one order item is required.';
  end if;

  insert into public.orders (
    customer_name, email, phone, address, city, postal, total
  )
  values (
    p_customer_name, p_email, p_phone, p_address, p_city, p_postal, p_total
  )
  returning * into created_order;

  insert into public.order_items (
    order_id, product_id, product_name, price, quantity
  )
  select
    created_order.id,
    nullif(item.value ->> 'product_id', '')::uuid,
    item.value ->> 'product_name',
    (item.value ->> 'price')::numeric,
    (item.value ->> 'quantity')::integer
  from pg_catalog.jsonb_array_elements(p_items) as item(value);

  return query
  select
    created_order.id,
    created_order.order_reference,
    created_order.receipt_number,
    created_order.created_at,
    created_order.payment_status;
end
$$;

revoke all on function public.create_order_with_items(text, text, text, text, text, text, numeric, jsonb)
  from public, anon, authenticated;
grant execute on function public.create_order_with_items(text, text, text, text, text, text, numeric, jsonb)
  to anon, authenticated;

notify pgrst, 'reload schema';
