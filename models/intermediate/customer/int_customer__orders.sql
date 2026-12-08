with completed as (
    select * from {{ ref('fct_orders') }}
    where order_status = 'completed' and customer_id is not null
),

items as (
    select f.customer_id, i.category, sum(i.net_amount) as net_amount
    from {{ ref('stg_ecommerce__order_items') }} i
    join completed f on f.order_id = i.order_id
    group by 1, 2
),

top_category as (
    select customer_id, category as top_category
    from items
    qualify row_number() over (partition by customer_id order by net_amount desc, category) = 1
)

select
    c.customer_id,
    count(*)                                                    as lifetime_orders,
    sum(c.recognized_revenue)                                   as lifetime_revenue,
    avg(c.recognized_revenue)                                   as avg_order_value,
    min(c.ordered_at)                                           as first_order_at,
    max(c.ordered_at)                                           as last_order_at,
    sum(case when c.ordered_at >= {{ dbt.dateadd('day', -365, as_of_date()) }} then 1 else 0 end) as orders_365d,
    sum(case when c.ordered_at >= {{ dbt.dateadd('day', -365, as_of_date()) }} then c.recognized_revenue else 0 end) as revenue_365d,
    avg(case when c.promo_code is not null then 1.0 else 0.0 end) as promo_order_share,
    max(t.top_category)                                         as top_category
from completed c
left join top_category t on c.customer_id = t.customer_id
group by c.customer_id
