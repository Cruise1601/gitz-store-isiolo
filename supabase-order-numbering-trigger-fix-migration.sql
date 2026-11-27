-- Apply after the order numbering migration to resolve the receipt_date
-- variable/column ambiguity in the order-number trigger.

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
