-- Best-known contact details and attributes per customer, with explicit survivorship rules.
with map as (
    select * from {{ ref('int_identity__customer_map') }}
),

account as (
    select m.customer_id, a.*
    from {{ ref('stg_ecommerce__customers') }} a
    join map m on m.node = 'account_id:' || a.account_id
    qualify row_number() over (partition by m.customer_id order by a.created_at desc) = 1
),

crm as (
    select m.customer_id, c.*
    from {{ ref('stg_crm__contacts') }} c
    join map m on m.node = 'crm_contact_id:' || c.crm_contact_id
    qualify row_number() over (partition by m.customer_id order by c.updated_at desc) = 1
),

identified_email as (
    -- the email a customer most often logs in / checks out with
    select m.customer_id, w.user_email as email
    from {{ ref('stg_web__events') }} w
    join map m on m.node = 'anonymous_id:' || w.anonymous_id
    where w.event_type = 'identify' and w.user_email is not null
    group by 1, 2
    qualify row_number() over (partition by m.customer_id order by count(*) desc, w.user_email) = 1
),

any_email as (
    select customer_id, min(identifier_value) as email
    from map where identifier_type = 'email'
    group by 1
),

counts as (
    select
        customer_id,
        sum(case when identifier_type = 'email' then 1 else 0 end)         as email_count,
        sum(case when identifier_type = 'phone' then 1 else 0 end)         as phone_count,
        sum(case when identifier_type = 'anonymous_id' then 1 else 0 end)  as device_count,
        sum(case when identifier_type = 'crm_contact_id' then 1 else 0 end) as crm_record_count,
        min(case when identifier_type = 'phone' then identifier_value end) as any_phone
    from map
    group by 1
),

lead as (
    select m.customer_id, l.lead_source, l.captured_at
    from {{ ref('stg_cdp__lead_captures') }} l
    join map m on m.node = 'email:' || l.email
    qualify row_number() over (partition by m.customer_id order by l.captured_at) = 1
)

select
    c.customer_id,
    -- survivorship: ecommerce account > login/checkout email > CRM > any linked email
    coalesce(a.email, ie.email, crm.email, ae.email)       as primary_email,
    coalesce(a.phone, crm.phone, c.any_phone)              as primary_phone,
    coalesce(a.first_name, crm.first_name)                 as first_name,
    coalesce(a.last_name, crm.last_name)                   as last_name,
    a.account_id,
    crm.crm_contact_id,
    crm.company_name,
    coalesce(crm.account_type = 'business', false)         as is_business,
    crm.loyalty_tier,
    a.zip_code,
    a.created_at                                           as account_created_at,
    l.lead_source,
    l.captured_at                                          as lead_captured_at,
    c.email_count,
    c.phone_count,
    c.device_count,
    c.crm_record_count
from counts c
left join account a          on c.customer_id = a.customer_id
left join crm                on c.customer_id = crm.customer_id
left join identified_email ie on c.customer_id = ie.customer_id
left join any_email ae       on c.customer_id = ae.customer_id
left join lead l             on c.customer_id = l.customer_id
