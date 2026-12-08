-- How much revenue each channel gets under each model: shows how the model choice shifts credit.
with by_channel as (
    select attribution_model, channel, sum(attributed_revenue) as attributed_revenue, sum(credit) as attributed_orders
    from {{ ref('fct_attribution') }}
    where ordered_at >= {{ dbt.dateadd('day', -365, as_of_date()) }}
    group by 1, 2
)

select
    *,
    attributed_revenue / sum(attributed_revenue) over (partition by attribution_model) as revenue_share
from by_channel
