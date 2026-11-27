-- Apply after supabase-order-numbering-migration.sql. Re-run to update the
-- order RPC with atomic inventory reservation.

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
  requested_product_count integer;
  updated_product_count integer;
begin
  if p_items is null or pg_catalog.jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Order items must be provided as an array.';
  end if;

  if pg_catalog.jsonb_array_length(p_items) = 0 then
    raise exception 'At least one order item is required.';
  end if;

  if exists (
    select 1
    from pg_catalog.jsonb_to_recordset(p_items) as item(
      product_id uuid,
      product_name text,
      price numeric,
      quantity integer
    )
    where item.product_id is null
      or item.product_name is null
      or item.price is null
      or item.price < 0
      or item.quantity is null
      or item.quantity <= 0
  ) then
    raise exception 'One or more order items are invalid.';
  end if;

  select count(distinct item.product_id)
  into requested_product_count
  from pg_catalog.jsonb_to_recordset(p_items) as item(product_id uuid);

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

  with requested as (
    select item.product_id, sum(item.quantity)::integer as quantity
    from pg_catalog.jsonb_to_recordset(p_items) as item(
      product_id uuid,
      product_name text,
      price numeric,
      quantity integer
    )
    group by item.product_id
  )
  update public.products as product
  set stock = product.stock - requested.quantity
  from requested
  where product.id = requested.product_id
    and product.stock >= requested.quantity;

  get diagnostics updated_product_count = row_count;
  if updated_product_count <> requested_product_count then
    raise exception 'One or more items are out of stock. Refresh the store and try again.';
  end if;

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
