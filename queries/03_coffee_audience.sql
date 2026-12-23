set search_path = receipt_analysis, pg_catalog;

select
    a.customer_id,
    c.full_name,
    a.purchases,
    a.last_purchase
from campaign_audience('Кофе', date '2026-06-01', 2) a
join customers c using (customer_id)
order by a.purchases desc, a.customer_id;
