select
    date_trunc('day', t.operated_at at time zone 'Europe/Moscow') as operation_date,
    t.transaction_id,
    t.customer_id,
    c.full_name as customer,
    m.city,
    m.name as merchant,
    coalesce(o.name, 'Нет чека') as operator_name,
    coalesce(pc.name, 'Нет чека') as category,
    b.name as brand,
    p.name as product,
    case when t.operation_kind = 'purchase' then t.transaction_id end as purchase_id,
    case when t.operation_kind = 'purchase' then r.receipt_id end as purchase_receipt,
    case when t.operation_kind = 'purchase' then coalesce(i.line_amount, t.amount) else 0 end as sales,
    case when t.operation_kind = 'refund' then coalesce(i.line_amount, t.amount) else 0 end as refunds,
    case when r.receipt_id is null and t.operation_kind = 'purchase' then t.amount else 0 end as missing
from receipt_analysis.bank_transactions t
join receipt_analysis.customers c using (customer_id)
join receipt_analysis.merchants m using (merchant_id)
left join receipt_analysis.receipts r using (transaction_id)
left join receipt_analysis.fiscal_operators o using (ofd_id)
left join receipt_analysis.receipt_items i using (receipt_id)
left join receipt_analysis.products p using (product_id)
left join receipt_analysis.brands b using (brand_id)
left join receipt_analysis.product_categories pc using (category_id)
