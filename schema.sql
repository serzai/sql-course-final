begin;

create schema receipt_analysis;
set local search_path = receipt_analysis, pg_catalog;

-- Клиенты
create table customers (
customer_id bigint primary key,
full_name text not null,
registered_on date not null
);

-- Торговые точки
create table merchants (
merchant_id bigint primary key,
name text not null,
city text not null
);

-- ОФД
create table fiscal_operators (
ofd_id bigint primary key,
name text not null unique
);

-- Категории продуктов
create table product_categories (
category_id bigint primary key,
name text not null unique
);

-- Бренды
create table brands (
brand_id bigint primary key,
name text not null unique
);

-- Продукты
create table products (
product_id bigint primary key,
category_id bigint not null references product_categories,
brand_id bigint not null references brands,
name text not null,
description text not null,
unique (brand_id, name)
);

-- Банковские транзакции
create table bank_transactions (
transaction_id bigint primary key,
customer_id bigint not null references customers,
merchant_id bigint not null references merchants,
payment_ref text not null unique,
operated_at timestamptz not null,
amount numeric(14,2) not null check (amount > 0 and amount <> 'NaN'),
operation_kind text not null check (operation_kind in ('purchase', 'refund'))
);

-- Чеки
create table receipts (
receipt_id bigint generated always as identity primary key,
transaction_id bigint not null unique references bank_transactions,
ofd_id bigint not null references fiscal_operators,
ofd_receipt_no text not null,
received_at timestamptz not null,
total_amount numeric(14,2) not null check (total_amount > 0 and total_amount <> 'NaN'),
unique (ofd_id, ofd_receipt_no)
);

-- Чековые позиции
create table receipt_items (
item_id bigint generated always as identity primary key,
receipt_id bigint not null references receipts,
line_no integer not null check (line_no > 0),
product_id bigint not null references products,
original_item_id bigint references receipt_items,
quantity numeric(14,3) not null check (quantity > 0 and quantity <> 'NaN'),
line_amount numeric(14,2) not null check (line_amount >= 0 and line_amount <> 'NaN'),
unique (receipt_id, line_no)
);

create index bank_transactions_customer_date_idx on bank_transactions (customer_id, operated_at);
create index bank_transactions_date_idx on bank_transactions (operated_at);
create index receipt_items_original_idx on receipt_items (original_item_id);

-- Триггер check_receipt сверяет итог чека с оплатой и проверяет порядок событий
create function check_receipt() returns trigger
language plpgsql
set search_path = pg_catalog, receipt_analysis
as $$
declare
operation bank_transactions%rowtype;
begin
select * into strict operation
from bank_transactions
where transaction_id = new.transaction_id;

if new.total_amount <> operation.amount then
raise exception 'Сумма чека не совпадает с суммой операции';
end if;

if new.received_at < operation.operated_at then
raise exception 'Чек получен раньше банковской операции';
end if;

return new;
end;
$$;

create trigger receipts_check
before insert on receipts
for each row execute function check_receipt();

-- Операция возврата должна ссылаться на продажу того же товара, клиента и магазина,
-- а так же сумма возврата не должна превышать сумму продажи
create function check_receipt_item() returns trigger
language plpgsql
set search_path = pg_catalog, receipt_analysis
as $$
declare
operation bank_transactions%rowtype;
original_operation bank_transactions%rowtype;
original_line receipt_items%rowtype;
returned_quantity numeric;
returned_amount numeric;
begin
select t.* into strict operation
from receipts r
join bank_transactions t using (transaction_id)
where r.receipt_id = new.receipt_id;

if operation.operation_kind = 'purchase' then
if new.original_item_id is not null then
raise exception 'У позиции продажи не должно быть исходной позиции';
end if;
return new;
end if;

if new.original_item_id is null then
raise exception 'Для возврата нужна исходная позиция покупки';
end if;

select * into strict original_line
from receipt_items
where item_id = new.original_item_id
for no key update;

select t.* into strict original_operation
from receipts r
join bank_transactions t using (transaction_id)
where r.receipt_id = original_line.receipt_id;

if original_operation.operation_kind <> 'purchase'
or original_line.product_id <> new.product_id
or original_operation.customer_id <> operation.customer_id
or original_operation.merchant_id <> operation.merchant_id
or original_operation.operated_at > operation.operated_at then
raise exception 'Исходная позиция не соответствует операции возврата';
end if;

select coalesce(sum(quantity), 0), coalesce(sum(line_amount), 0)
into returned_quantity, returned_amount
from receipt_items
where original_item_id = original_line.item_id;

if returned_quantity + new.quantity > original_line.quantity
or returned_amount + new.line_amount > original_line.line_amount then
raise exception 'Возврат превышает остаток по позиции покупки';
end if;

return new;
end;
$$;

create trigger receipt_items_check
before insert on receipt_items
for each row execute function check_receipt_item();

-- Функция импорта чека
create function import_receipt(
p_ofd_id bigint,
p_ofd_receipt_no text,
p_payment_ref text,
p_received_at timestamptz,
p_total_amount numeric,
p_items jsonb
) returns bigint
language plpgsql
set search_path = pg_catalog, receipt_analysis
as $$
declare
matched_transaction_id bigint;
new_receipt_id bigint;
items_total numeric;
begin
if jsonb_typeof(p_items) is distinct from 'array' then
raise exception 'Позиции чека должны быть массивом JSON';
end if;
if jsonb_array_length(p_items) = 0 then
raise exception 'В чеке должна быть хотя бы одна позиция';
end if;

select transaction_id into matched_transaction_id
from bank_transactions
where payment_ref = p_payment_ref;

if not found then
raise exception 'Банковская операция не найдена по ID оплаты %', p_payment_ref;
end if;

insert into receipts (transaction_id, ofd_id, ofd_receipt_no, received_at, total_amount)
values (matched_transaction_id, p_ofd_id, p_ofd_receipt_no, p_received_at, p_total_amount)
returning receipt_id into new_receipt_id;

insert into receipt_items (receipt_id, line_no, product_id, original_item_id, quantity, line_amount)
select new_receipt_id, i.line_no, i.product_id, original.item_id, i.quantity, i.line_amount
from jsonb_to_recordset(p_items) as i (
    line_no integer, product_id bigint, quantity numeric, line_amount numeric,
    original_receipt_no text, original_line_no integer
)
left join receipts r on r.ofd_id = p_ofd_id and r.ofd_receipt_no = i.original_receipt_no
left join receipt_items original on original.receipt_id = r.receipt_id
    and original.line_no = i.original_line_no
order by original.item_id, i.line_no;

select sum(i.line_amount) into items_total
from receipt_items i
where i.receipt_id = new_receipt_id;

if items_total <> (select r.total_amount from receipts r where r.receipt_id = new_receipt_id) then
raise exception 'Сумма позиций не совпадает с итогом чека';
end if;

return new_receipt_id;
end;
$$;

-- Функция для выборки аудитории предложения кешбэка
create function campaign_audience(p_category text, p_until date, p_min_purchases integer)
returns table (customer_id bigint, purchases bigint, last_purchase date)
language plpgsql stable
set search_path = pg_catalog, receipt_analysis
as $$
declare
period_start timestamptz := (p_until - 30)::timestamp at time zone 'Europe/Moscow';
period_end timestamptz := p_until::timestamp at time zone 'Europe/Moscow';
begin
if p_category is null or p_until is null or p_min_purchases is null or p_min_purchases < 1 then
raise exception 'Укажите категорию, дату окончания и положительный порог покупок';
end if;

return query
select t.customer_id, count(distinct r.receipt_id),
max((t.operated_at at time zone 'Europe/Moscow')::date)
from bank_transactions t
join receipts r using (transaction_id)
join receipt_items i using (receipt_id)
join products p using (product_id)
join product_categories c using (category_id)
where t.operation_kind = 'purchase'
and t.operated_at >= period_start and t.operated_at < period_end
and c.name = p_category
and i.quantity > (
select coalesce(sum(ri.quantity), 0)
from receipt_items ri
join receipts rr on rr.receipt_id = ri.receipt_id
join bank_transactions rt on rt.transaction_id = rr.transaction_id
where ri.original_item_id = i.item_id and rt.operated_at < period_end
)
group by t.customer_id
having count(distinct r.receipt_id) >= p_min_purchases;
end;
$$;

commit;
