-- Apply after supabase-schema.sql and supabase-order-confirmation-migration.sql.

create sequence if not exists public.order_reference_seq;

create table if not exists public.daily_receipt_counters (
  receipt_date date primary key,
  last_value bigint not null check (last_value > 0)
);

alter table public.orders
  add column if not exists order_reference text,
  add column if not exists receipt_number text;

with current_max as (
  select coalesce(max(substring(order_reference from '^GSI-([0-9]+)$')::bigint), 0) as value
  from public.orders
  where order_reference ~ '^GSI-[0-9]+$'
), missing_orders as (
  select orders.id,
         row_number() over (order by orders.created_at, orders.id) + current_max.value as value
  from public.orders
  cross join current_max
  where orders.order_reference is null
)
update public.orders
set order_reference = 'GSI-' || lpad(missing_orders.value::text, greatest(6, length(missing_orders.value::text)), '0')
from missing_orders
where public.orders.id = missing_orders.id;

with existing_receipts as (
  select (created_at at time zone 'Africa/Nairobi')::date as receipt_date,
         max(substring(receipt_number from '/([0-9]+)$')::bigint) as value
  from public.orders
  where receipt_number ~ '^[0-9]{8}/[0-9]+$'
  group by (created_at at time zone 'Africa/Nairobi')::date
), missing_orders as (
  select orders.id,
         (orders.created_at at time zone 'Africa/Nairobi')::date as receipt_date,
         row_number() over (
           partition by (orders.created_at at time zone 'Africa/Nairobi')::date
           order by orders.created_at, orders.id
         ) + coalesce(existing_receipts.value, 0) as value
  from public.orders
  left join existing_receipts
    on existing_receipts.receipt_date = (orders.created_at at time zone 'Africa/Nairobi')::date
  where orders.receipt_number is null
)
update public.orders
set receipt_number =
  to_char(missing_orders.receipt_date, 'YYYYDDMM') || '/' ||
  lpad(missing_orders.value::text, greatest(4, length(missing_orders.value::text)), '0')
from missing_orders
where public.orders.id = missing_orders.id;

insert into public.daily_receipt_counters as counters (receipt_date, last_value)
select (created_at at time zone 'Africa/Nairobi')::date,
       max(substring(receipt_number from '/([0-9]+)$')::bigint)
from public.orders
where receipt_number ~ '^[0-9]{8}/[0-9]+$'
group by (created_at at time zone 'Africa/Nairobi')::date
on conflict (receipt_date) do update
set last_value = greatest(counters.last_value, excluded.last_value);

do $$
declare
  sequence_value bigint;
  sequence_called boolean;
  highest_reference bigint;
begin
  select last_value, is_called
  into sequence_value, sequence_called
  from public.order_reference_seq;

  select coalesce(max(substring(order_reference from '^GSI-([0-9]+)$')::bigint), 0)
  into highest_reference
  from public.orders
  where order_reference ~ '^GSI-[0-9]+$';

  if sequence_called or highest_reference > 0 then
    perform setval(
      'public.order_reference_seq',
      greatest(sequence_value, highest_reference, 1),
      true
    );
  else
    perform setval('public.order_reference_seq', 1, false);
  end if;
end
$$;

create or replace function public.assign_order_numbers()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  reference_value bigint;
  v_receipt_date date;
  receipt_value bigint;
begin
  reference_value := nextval('public.order_reference_seq');
  new.order_reference :=
    'GSI-' || lpad(reference_value::text, greatest(6, length(reference_value::text)), '0');

  v_receipt_date := (coalesce(new.created_at, now()) at time zone 'Africa/Nairobi')::date;
  insert into public.daily_receipt_counters as counters (receipt_date, last_value)
  values (v_receipt_date, 1)
  on conflict (receipt_date) do update
    set last_value = counters.last_value + 1
  returning last_value into receipt_value;

  new.receipt_number :=
    to_char(v_receipt_date, 'YYYYDDMM') || '/' ||
    lpad(receipt_value::text, greatest(4, length(receipt_value::text)), '0');
  return new;
end
$$;

drop trigger if exists assign_order_numbers on public.orders;
create trigger assign_order_numbers
before insert on public.orders
for each row execute function public.assign_order_numbers();

alter table public.orders
  alter column order_reference set not null,
  alter column receipt_number set not null;

create unique index if not exists orders_order_reference_key
  on public.orders (order_reference);
create unique index if not exists orders_receipt_number_key
  on public.orders (receipt_number);

revoke all on public.daily_receipt_counters from public, anon, authenticated;
revoke all on sequence public.order_reference_seq from public, anon, authenticated;
