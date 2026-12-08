select
    event_id,
    anonymous_id,
    cast(event_ts as timestamp)             as event_at,
    event_type,
    page_path,
    nullif(utm_source, '')                  as utm_source,
    nullif(utm_medium, '')                  as utm_medium,
    nullif(utm_campaign, '')                as utm_campaign,
    nullif(referrer, '')                    as referrer,
    device_type,
    {{ normalize_email('user_email') }}     as user_email,
    nullif(order_id, '')                    as order_id,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'web_events') }}
