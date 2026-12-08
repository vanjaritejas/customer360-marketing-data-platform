-- Monthly spend, delivery and attributed results per campaign and attribution model.
{% set models = ['first_touch', 'last_touch', 'linear', 'time_decay', 'position_based'] %}

with spend as (
    select
        campaign_id,
        {{ dbt.date_trunc('month', 'spend_date') }}  as month,
        sum(impressions)                             as impressions,
        sum(clicks)                                  as clicks,
        sum(spend)                                   as spend
    from {{ ref('stg_ads__spend_daily') }}
    group by 1, 2
),

results as (
    select
        campaign_id,
        {{ dbt.date_trunc('month', 'ordered_at') }}  as month,
        attribution_model,
        sum(credit)                                  as attributed_orders,
        sum(attributed_revenue)                      as attributed_revenue
    from {{ ref('fct_attribution') }}
    where campaign_id is not null
    group by 1, 2, 3
),

grid as (
    -- every campaign-month that had spend or results, under every model
    select distinct campaign_id, month, m.attribution_model
    from (select campaign_id, month from spend union select campaign_id, month from results) cm
    cross join (
        {% for m in models %}select '{{ m }}' as attribution_model{{ " union all " if not loop.last }}{% endfor %}
    ) m
)

select
    g.month,
    g.campaign_id,
    c.campaign_name,
    c.channel,
    c.platform,
    c.objective,
    g.attribution_model,
    coalesce(s.impressions, 0)                                       as impressions,
    coalesce(s.clicks, 0)                                            as clicks,
    coalesce(s.spend, 0)                                             as spend,
    coalesce(r.attributed_orders, 0)                                 as attributed_orders,
    coalesce(r.attributed_revenue, 0)                                as attributed_revenue,
    coalesce(r.attributed_revenue, 0) / nullif(s.spend, 0)           as roas,
    s.spend / nullif(r.attributed_orders, 0)                         as cost_per_order
from grid g
join {{ ref('stg_marketing__campaigns') }} c on g.campaign_id = c.campaign_id
left join spend s   on g.campaign_id = s.campaign_id and g.month = s.month
left join results r on g.campaign_id = r.campaign_id and g.month = r.month and g.attribution_model = r.attribution_model
