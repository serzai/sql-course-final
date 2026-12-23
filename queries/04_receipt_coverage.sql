set search_path = receipt_analysis, pg_catalog;

select
    m.name as merchant, count(*) as purchases,
    count(r.receipt_id) as with_receipt,
    round(100.0 * count(r.receipt_id) / count(*), 1) as coverage_pct,
    coalesce(sum(t.amount) filter (where r.receipt_id is null), 0) as missing_rub
from bank_transactions t
join merchants m using (merchant_id)
left join receipts r using (transaction_id)
where t.operation_kind = 'purchase'
    and t.operated_at >= '2026-05-01'
    and t.operated_at < '2026-06-01'
group by m.merchant_id, m.name
order by coverage_pct, merchant;
