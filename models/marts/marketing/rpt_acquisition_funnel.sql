-- Lead → first purchase conversion by lead source and capture month.
with leads as (
    select
        l.lead_id, l.lead_source, l.captured_at, m.customer_id,
        c.first_order_at
    from {{ ref('stg_cdp__lead_captures') }} l
    join {{ ref('int_identity__customer_map') }} m on m.node = 'email:' || l.email
    left join {{ ref('dim_customer_360') }} c on m.customer_id = c.customer_id
),

classified as (
    select
        *,
        first_order_at is not null and first_order_at < captured_at as was_existing_customer,
        case when first_order_at >= captured_at
             then {{ dbt.datediff('captured_at', 'first_order_at', 'day') }} end as days_to_first_order,
        {{ dbt.datediff('captured_at', as_of_date(), 'day') }} as days_since_capture
    from leads
)

select
    {{ dbt.date_trunc('month', 'captured_at') }}                     as capture_month,
    lead_source,
    count(*)                                                         as leads,
    sum(case when was_existing_customer then 1 else 0 end)           as existing_customers,
    sum(case when not was_existing_customer then 1 else 0 end)       as net_new_leads,
    sum(case when days_to_first_order <= 30 then 1 else 0 end)       as converted_30d,
    sum(case when days_to_first_order <= 90 then 1 else 0 end)       as converted_90d,
    sum(case when days_to_first_order <= 30 then 1 else 0 end) * 1.0
        / nullif(sum(case when not was_existing_customer then 1 else 0 end), 0) as conversion_rate_30d,
    -- only leads old enough to have had 90 days count in the 90-day rate
    sum(case when days_to_first_order <= 90 then 1 else 0 end) * 1.0
        / nullif(sum(case when not was_existing_customer and days_since_capture >= 90 then 1 else 0 end), 0) as conversion_rate_90d,
    avg(days_to_first_order)                                         as avg_days_to_first_order
from classified
group by 1, 2
