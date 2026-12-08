{#
  Feature table for personalisation / next-best-action models: one row per
  customer with a known purchase or engagement history. Includes a
  rules-based `baseline_next_best_action` that any ML model should beat.
#}
{% set categories = ['Paper', 'Ink & Toner', 'Furniture', 'Technology', 'Breakroom', 'Cleaning', 'School Supplies'] %}

with category_spend as (
    select
        f.customer_id,
        {% for c in categories %}
        sum(case when i.category = '{{ c }}' then i.net_amount else 0 end) as spend_{{ c | lower | replace(' & ', '_') | replace(' ', '_') }},
        max(case when i.category = '{{ c }}' then f.ordered_at end)       as last_{{ c | lower | replace(' & ', '_') | replace(' ', '_') }}_order_at,
        {% endfor %}
        sum(i.net_amount) as total_spend
    from {{ ref('fct_orders') }} f
    join {{ ref('stg_ecommerce__order_items') }} i on f.order_id = i.order_id
    where f.order_status = 'completed' and f.customer_id is not null
    group by 1
),

platform as (
    select customer_id, platform as preferred_platform
    from {{ ref('fct_orders') }}
    where customer_id is not null
    group by 1, 2
    qualify row_number() over (partition by customer_id order by count(*) desc, platform) = 1
),

features as (
    select
        c.customer_id,
        c.lifecycle_stage,
        c.rfm_segment,
        c.is_business,
        c.loyalty_tier,
        c.days_since_last_order,
        coalesce(c.orders_365d, 0)                                       as orders_365d,
        coalesce(c.revenue_365d, 0)                                      as revenue_365d,
        c.avg_order_value,
        c.promo_order_share,
        c.predicted_clv_12m,
        {% for c_ in categories %}
        {% set k = c_ | lower | replace(' & ', '_') | replace(' ', '_') %}
        coalesce(cs.spend_{{ k }} / nullif(cs.total_spend, 0), 0)        as share_{{ k }},
        {% endfor %}
        {{ dbt.datediff('cs.last_ink_toner_order_at', as_of_date(), 'day') }} as days_since_ink_toner_order,
        c.email_sends_90d,
        case when c.email_sends_90d > 0 then c.email_opens_90d * 1.0 / c.email_sends_90d end  as email_open_rate_90d,
        case when c.email_sends_90d > 0 then c.email_clicks_90d * 1.0 / c.email_sends_90d end as email_click_rate_90d,
        c.sessions_30d,
        c.is_cart_abandoner_7d,
        p.preferred_platform,
        c.has_email_consent,
        c.has_ads_consent
    from {{ ref('dim_customer_360') }} c
    left join category_spend cs on c.customer_id = cs.customer_id
    left join platform p        on c.customer_id = p.customer_id
    where c.lifetime_orders is not null or c.sessions_30d > 0 or c.email_sends_90d > 0
)

select
    *,
    case
        when is_cart_abandoner_7d                                   then 'cart_reminder'
        when lifecycle_stage = 'new'                                then 'welcome_cross_sell'
        when share_ink_toner >= 0.3 and days_since_ink_toner_order between 45 and 120
                                                                    then 'ink_toner_replenishment'
        when lifecycle_stage in ('at_risk', 'lapsed')               then 'winback_offer'
        when lifecycle_stage = 'prospect'                           then 'first_purchase_offer'
        else 'weekly_deals'
    end as baseline_next_best_action
from features
