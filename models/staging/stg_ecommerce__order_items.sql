select
    order_id,
    cast(line_number as integer)                                    as line_number,
    order_id || '-' || line_number                                  as order_item_id,
    sku,
    category,
    cast(quantity as integer)                                       as quantity,
    cast(unit_price as decimal(12, 2))                              as unit_price,
    cast(discount_amount as decimal(12, 2))                         as discount_amount,
    cast(quantity as integer) * cast(unit_price as decimal(12, 2))  as gross_amount,
    cast(quantity as integer) * cast(unit_price as decimal(12, 2))
        - cast(discount_amount as decimal(12, 2))                   as net_amount,
    cast(_loaded_at as timestamp)                                   as _loaded_at
from {{ source('raw', 'order_items') }}
