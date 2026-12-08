{#
  Customer 360: one row per resolved customer, combining profile, purchase
  history, engagement, consent and segments.

  Lifecycle stages (relative to as_of_date):
    prospect  no completed order
    new       first order in the last 30 days
    active    last order within 90 days
    at_risk   last order 91-180 days ago
    lapsed    last order more than 180 days ago
#}
with base as (
    select
        p.*,
        o.lifetime_orders,
        o.lifetime_revenue,
        o.avg_order_value,
        o.first_order_at,
        o.last_order_at,
        o.orders_365d,
        o.revenue_365d,
        o.promo_order_share,
        o.top_category,
        coalesce(e.email_sends_90d, 0)    as email_sends_90d,
        coalesce(e.email_opens_90d, 0)    as email_opens_90d,
        coalesce(e.email_clicks_90d, 0)   as email_clicks_90d,
        coalesce(e.sessions_30d, 0)       as sessions_30d,
        e.last_seen_at,
        coalesce(e.is_cart_abandoner_7d, false) as is_cart_abandoner_7d,
        coalesce(c.has_email_consent, false)    as has_email_consent,
        coalesce(c.has_ads_consent, false)      as has_ads_consent,
        {{ dbt.datediff('o.last_order_at', as_of_date(), 'day') }}  as days_since_last_order,
        {{ dbt.datediff('o.first_order_at', as_of_date(), 'day') }} as days_since_first_order
    from {{ ref('int_customer__profile') }} p
    left join {{ ref('int_customer__orders') }} o     on p.customer_id = o.customer_id
    left join {{ ref('int_customer__engagement') }} e on p.customer_id = e.customer_id
    left join {{ ref('int_customer__consent') }} c    on p.customer_id = c.customer_id
),

staged as (
    select
        *,
        case
            when lifetime_orders is null       then 'prospect'
            when days_since_first_order <= 30  then 'new'
            when days_since_last_order <= 90   then 'active'
            when days_since_last_order <= 180  then 'at_risk'
            else 'lapsed'
        end as lifecycle_stage
    from base
),

rfm as (
    -- quintiles among buyers; 5 = best. Ties broken deterministically.
    select
        customer_id,
        ntile(5) over (order by days_since_last_order desc, customer_id)           as recency_score,
        ntile(5) over (order by lifetime_orders, lifetime_revenue, customer_id)    as frequency_score,
        ntile(5) over (order by lifetime_revenue, customer_id)                     as monetary_score
    from staged
    where lifetime_orders is not null
)

select
    s.*,
    r.recency_score,
    r.frequency_score,
    r.monetary_score,
    case
        when r.customer_id is null                              then 'prospect'
        when r.recency_score >= 4 and r.frequency_score >= 4    then 'champions'
        when r.recency_score >= 3 and r.frequency_score >= 3    then 'loyal'
        when r.recency_score >= 4 and r.frequency_score <= 2    then 'promising'
        when r.recency_score <= 2 and r.frequency_score >= 3    then 'at_risk_valuable'
        when r.recency_score <= 2 and r.frequency_score <= 2    then 'hibernating'
        else 'needs_attention'
    end as rfm_segment,
    {#
      Heuristic 12-month CLV (gross margin), not a fitted model:
      expected orders = last-365-day order rate (at least lifetime rate)
      x survival factor by lifecycle stage, times AOV, times margin.
    #}
    round(
        coalesce(
            greatest(s.orders_365d, 1)
            * case s.lifecycle_stage
                when 'new' then 0.60 when 'active' then 0.80
                when 'at_risk' then 0.45 when 'lapsed' then 0.15 else 0 end
            * s.avg_order_value
            * {{ var('gross_margin_rate') }},
        0), 2) as predicted_clv_12m
from staged s
left join rfm r on s.customer_id = r.customer_id
