{#
  Consent compliance, checked independently of the consent logic in the
  models: rebuild each email's latest ads consent straight from the CDP log
  and fail if any exported customer has an email whose latest status is not
  'granted'.
#}
with latest as (
    select email, status
    from {{ ref('stg_cdp__consent_events') }}
    where purpose = 'ads_personalization'
    qualify row_number() over (partition by email order by updated_at desc, consent_event_id desc) = 1
),

exported as (
    select distinct c.customer_id
    from {{ ref('export_ads_audiences') }} e
    join {{ ref('dim_customer_360') }} c on e.external_id_sha256 = {{ sha256('c.customer_id') }}
    union
    select distinct c.customer_id
    from {{ ref('export_capi_conversions') }} e
    join {{ ref('dim_customer_360') }} c on e.external_id = {{ sha256('c.customer_id') }}
),

customer_emails as (
    select x.customer_id, m.identifier_value as email
    from exported x
    join {{ ref('int_identity__customer_map') }} m
      on m.customer_id = x.customer_id and m.identifier_type = 'email'
)

select ce.customer_id, ce.email, l.status
from customer_emails ce
left join latest l on ce.email = l.email
where l.status in ('revoked', 'denied')
   or ce.customer_id not in (
        select ce2.customer_id from customer_emails ce2
        join latest l2 on ce2.email = l2.email and l2.status = 'granted')
