select
    cast(spend_date as date)                as spend_date,
    platform,
    campaign_id,
    cast(impressions as bigint)             as impressions,
    cast(clicks as bigint)                  as clicks,
    cast(spend as decimal(12, 2))           as spend,
    currency,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'ad_spend_daily') }}
