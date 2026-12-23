select
    date_trunc('day', t.operated_at at time zone 'Europe/Moscow') as operation_date,
    m.name as merchant,
    case t.operation_kind when 'purchase' then 'Покупка' else 'Возврат' end as operation,
    t.amount,
    case when t.operation_kind = 'purchase' then t.amount else 0 end as purchase_rub,
    case when t.operation_kind = 'refund' then t.amount else 0 end as refund_rub
from receipt_analysis.bank_transactions t
join receipt_analysis.merchants m using (merchant_id)
