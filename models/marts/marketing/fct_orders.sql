with items as (
    select
        order_id,
        count(*)               as line_count,
        sum(quantity)          as units,
        sum(gross_amount)      as gross_amount,
        sum(discount_amount)   as discount_amount,
        sum(net_amount)        as net_amount
    from {{ ref('stg_ecommerce__order_items') }}
    group by order_id
),

orders as (
    select
        o.*,
        coalesce(acct.customer_id, guest.customer_id) as customer_id
    from {{ ref('stg_ecommerce__orders') }} o
    left join {{ ref('int_identity__customer_map') }} acct
      on acct.node = 'account_id:' || o.account_id
    left join {{ ref('int_identity__customer_map') }} guest
      on guest.node = 'email:' || o.guest_email
)

select
    o.order_id,
    o.customer_id,
    o.ordered_at,
    cast(o.ordered_at as date)                                  as order_date,
    o.platform,
    o.order_status,
    o.promo_code,
    o.account_id is null                                        as is_guest_checkout,
    i.line_count,
    i.units,
    i.gross_amount,
    i.discount_amount,
    i.net_amount,
    -- only completed orders count as revenue
    case when o.order_status = 'completed' then i.net_amount else 0 end as recognized_revenue,
    case when o.order_status = 'completed'
         then row_number() over (
              partition by o.customer_id, o.order_status = 'completed'
              order by o.ordered_at, o.order_id)
    end                                                         as customer_order_number
from orders o
join items i on o.order_id = i.order_id
