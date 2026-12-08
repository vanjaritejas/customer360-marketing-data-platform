select
    campaign_id,
    campaign_name,
    channel,
    platform,
    objective,
    utm_campaign,
    cast(start_date as date)                as start_date,
    cast(nullif(end_date, '') as date)      as end_date
from {{ source('raw', 'campaigns') }}
