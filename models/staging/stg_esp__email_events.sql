select
    email_event_id,
    message_id,
    campaign_id,
    {{ normalize_email('email') }}          as email,
    event_type,
    cast(event_ts as timestamp)             as event_at,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'email_events') }}
