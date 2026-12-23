set search_path = receipt_analysis, pg_catalog;

with brand_sales as (
select
    b.brand_id,
    b.name as brand,
    sum(case when t.operation_kind = 'purchase' then i.quantity else -i.quantity end) as units,
    sum(case when t.operation_kind = 'purchase' then i.line_amount else -i.line_amount end) as net_rub
from brands b
join products p using (brand_id)
join product_categories c using (category_id)
join receipt_items i using (product_id)
join receipts r using (receipt_id)
join bank_transactions t using (transaction_id)
where c.name = 'Мороженое'
    and t.operated_at >= '2026-05-01'
    and t.operated_at < '2026-06-01'
group by b.brand_id, b.name
)
select
    row_number() over (order by units desc, brand, brand_id) as place,
    brand,
    units,
    net_rub
from brand_sales
where units > 0
order by place
limit 10;
