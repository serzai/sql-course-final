set search_path = receipt_analysis, pg_catalog;

with customer_totals as (
select
    customer_id,
    sum(case when operation_kind = 'purchase' then amount else -amount end) as net_rub
from bank_transactions
where operated_at >= '2026-05-01'
    and operated_at < '2026-06-01'
group by customer_id
)
select
    c.customer_id,
    c.full_name,
    t.net_rub
from customer_totals t
join customers c using (customer_id)
where t.net_rub > (select avg(net_rub) from customer_totals)
order by t.net_rub desc, c.customer_id;
