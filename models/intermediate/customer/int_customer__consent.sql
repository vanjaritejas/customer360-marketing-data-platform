{#
  Customer-level consent, conservative by design:
    granted  = at least one of the customer's emails has a latest status of 'granted'
               AND none of their emails has a latest status of 'revoked' or 'denied'.
  Absence of a record means no consent (opt-in regime).
#}
with latest as (
    select email, purpose, status, updated_at
    from {{ ref('stg_cdp__consent_events') }}
    where email is not null
    qualify row_number() over (partition by email, purpose order by updated_at desc, consent_event_id desc) = 1
),

by_customer as (
    select
        m.customer_id,
        l.purpose,
        max(case when l.status = 'granted' then 1 else 0 end)              as any_granted,
        max(case when l.status in ('revoked', 'denied') then 1 else 0 end) as any_withheld,
        max(l.updated_at)                                                  as consent_updated_at
    from latest l
    join {{ ref('int_identity__customer_map') }} m on m.node = 'email:' || l.email
    group by 1, 2
)

select
    customer_id,
    coalesce(max(case when purpose = 'email_marketing'     then any_granted = 1 and any_withheld = 0 end), false) as has_email_consent,
    coalesce(max(case when purpose = 'ads_personalization' then any_granted = 1 and any_withheld = 0 end), false) as has_ads_consent,
    max(consent_updated_at) as consent_updated_at
from by_customer
group by customer_id
