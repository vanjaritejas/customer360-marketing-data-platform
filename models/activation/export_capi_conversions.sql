{#
  Server-side conversion events (Meta Conversions API shape) for the last 7
  days of completed orders, so ad platforms can optimise on real purchases.
  event_id = order_id lets the platform de-duplicate against the browser pixel.
#}
select
    'Purchase'                                          as event_name,
    {{ epoch_seconds('o.ordered_at') }}                 as event_time,
    o.order_id                                          as event_id,
    case when o.platform = 'app' then 'app' else 'website' end as action_source,
    {{ sha256('c.primary_email') }}                     as em,
    case when c.primary_phone is not null then {{ sha256("'1' || c.primary_phone") }} end as ph,
    {{ sha256('c.customer_id') }}                       as external_id,
    o.recognized_revenue                                as value,
    'USD'                                               as currency
from {{ ref('fct_orders') }} o
join {{ ref('dim_customer_360') }} c on o.customer_id = c.customer_id
where o.order_status = 'completed'
  and o.ordered_at >= {{ dbt.dateadd('day', -7, as_of_date()) }}
  and c.has_ads_consent
  and c.primary_email is not null
