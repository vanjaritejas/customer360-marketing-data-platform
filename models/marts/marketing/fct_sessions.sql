-- Web/app sessions resolved to a customer (when the device is known) and a campaign.
select
    s.session_id,
    s.anonymous_id,
    m.customer_id,
    s.session_started_at,
    s.session_ended_at,
    s.channel,
    c.campaign_id,
    s.utm_source,
    s.utm_medium,
    s.utm_campaign,
    s.referrer,
    s.landing_page,
    s.device_type,
    s.event_count,
    s.page_views,
    s.product_views,
    s.has_add_to_cart,
    s.has_order,
    s.order_id
from {{ ref('int_web__sessions') }} s
left join {{ ref('int_identity__customer_map') }} m
  on m.node = 'anonymous_id:' || s.anonymous_id
left join {{ ref('stg_marketing__campaigns') }} c
  on c.utm_campaign = s.utm_campaign
