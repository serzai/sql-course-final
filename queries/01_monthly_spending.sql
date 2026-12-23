set search_path = receipt_analysis, pg_catalog;

select
    c.name as category,
    sum(i.line_amount) filter (where t.operation_kind = 'purchase') as purchases_rub,
    coalesce(sum(i.line_amount) filter (where t.operation_kind = 'refund'), 0) as refunds_rub,
    sum(case when t.operation_kind = 'purchase' then i.line_amount else -i.line_amount end) as net_rub
from bank_transactions t
join receipts r using (transaction_id)
join receipt_items i using (receipt_id)
join products p using (product_id)
join product_categories c using (category_id)
where t.customer_id = 1
    and t.operated_at >= '2026-05-01'
    and t.operated_at < '2026-06-01'
group by c.name
order by net_rub desc, c.name;
