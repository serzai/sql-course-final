begin;
set local search_path = receipt_analysis, pg_catalog;

-- Моделируем ситуацию, когда человек купил две пачки кофе, а затем вернул одну из них

-- Добавляем новый чек через import_receipt
select import_receipt(
    1,
    'demo-1010',
    'pay-1010',
    '2026-05-25 16:00:00+03',
    850.00,
    '[{"line_no":1,"product_id":101,"quantity":2,"line_amount":850.00}]'
) as purchase_receipt_id;

-- Транзакция на возврат
insert into bank_transactions
(transaction_id, customer_id, merchant_id, payment_ref, operated_at, amount, operation_kind)
values (9001, 1, 1, 'demo-refund-9001', '2026-05-26 12:00:00+03', 425.00, 'refund');

-- Чек на возврат
select import_receipt(
    1,
    'demo-9001',
    'demo-refund-9001',
    '2026-05-26 12:05:00+03',
    425.00,
    '[{"line_no":1,"product_id":101,"quantity":1,"line_amount":425.00,
       "original_receipt_no":"demo-1010","original_line_no":1}]'
) as refund_receipt_id;

select
    t.payment_ref,
    t.operation_kind,
    p.name as product,
    i.quantity,
    i.line_amount,
    i.original_item_id is not null as linked_to_purchase
from bank_transactions t
join receipts r using (transaction_id)
join receipt_items i using (receipt_id)
join products p using (product_id)
where t.payment_ref in ('pay-1010', 'demo-refund-9001')
order by t.operated_at;

rollback;
