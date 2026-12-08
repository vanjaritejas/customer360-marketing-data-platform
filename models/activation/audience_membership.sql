-- Rule-based audiences. Definitions and governance metadata live in seeds/audience_definitions.csv.
with c as (
    select c.*, f.share_ink_toner,
           ntile(5) over (order by c.lifetime_revenue desc nulls last, c.customer_id) as revenue_quintile
    from {{ ref('dim_customer_360') }} c
    left join {{ ref('customer_features') }} f on c.customer_id = f.customer_id
),

members as (
    select customer_id, 'cart_abandoners_7d' as audience_name from c where is_cart_abandoner_7d
    union all
    select customer_id, 'lapsed_high_value' from c
    where lifecycle_stage in ('at_risk', 'lapsed') and revenue_quintile = 1
    union all
    select customer_id, 'champions_lookalike_seed' from c where rfm_segment = 'champions'
    union all
    select customer_id, 'new_customer_welcome' from c where lifecycle_stage = 'new'
    union all
    select customer_id, 'b2b_ink_toner_replenishment' from c
    where is_business and share_ink_toner >= 0.3 and days_since_last_order >= 45
)

select
    m.customer_id,
    m.audience_name,
    d.destination,
    d.required_consent,
    case d.required_consent
        when 'ads_personalization' then c.has_ads_consent
        when 'email_marketing'     then c.has_email_consent
    end as is_activatable
from members m
join {{ ref('audience_definitions') }} d on m.audience_name = d.audience_name
join c on m.customer_id = c.customer_id
