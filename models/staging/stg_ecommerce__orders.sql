-- Order headers, de-duplicated: retried extracts can land the same order twice.
with source as (
    select * from {{ source('raw', 'orders') }}
)

select
    order_id,
    nullif(account_id, '')                  as account_id,
    {{ normalize_email('guest_email') }}    as guest_email,
    cast(order_ts as timestamp)             as ordered_at,
    platform,
    order_status,
    nullif(promo_code, '')                  as promo_code,
    currency,
    cast(_loaded_at as timestamp)           as _loaded_at
from source
qualify row_number() over (partition by order_id order by _loaded_at desc) = 1
