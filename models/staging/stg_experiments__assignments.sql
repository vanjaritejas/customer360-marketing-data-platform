select
    experiment_id,
    campaign_id,
    {{ normalize_email('email') }}          as email,
    variant,
    cast(assigned_at as timestamp)          as assigned_at
from {{ source('raw', 'experiment_assignments') }}
