select
    lead_id,
    {{ normalize_email('email') }}          as email,
    lead_source,
    zip_code,
    cast(captured_at as timestamp)          as captured_at,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'lead_captures') }}
