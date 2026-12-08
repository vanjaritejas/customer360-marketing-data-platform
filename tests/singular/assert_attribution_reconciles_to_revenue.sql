-- Every model must hand out exactly the recognised revenue: no revenue invented or lost.
with orders as (
    select sum(recognized_revenue) as revenue
    from {{ ref('fct_orders') }}
    where order_status = 'completed' and customer_id is not null
)
select a.attribution_model, sum(a.attributed_revenue) as attributed, max(o.revenue) as recognized
from {{ ref('fct_attribution') }} a
cross join orders o
group by 1
having abs(sum(a.attributed_revenue) - max(o.revenue)) > 0.01
