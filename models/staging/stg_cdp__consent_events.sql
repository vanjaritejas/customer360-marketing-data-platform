select
    consent_event_id,
    {{ normalize_email('email') }}          as email,
    purpose,
    status,
    source                                  as consent_source,
    cast(updated_at as timestamp)           as updated_at,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'consent_events') }}
