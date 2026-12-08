{#
  Identity graph edges. Each row says "these two identifiers were observed on
  the same record", so they belong to the same person.

  Node format: '<identifier_type>:<value>'.
  Identifier types: email, phone, account_id, crm_contact_id, anonymous_id.

  Guardrail: a phone shared by too many distinct emails is a placeholder or a
  shared switchboard (000-000-0000, 555-555-5555) and would wrongly merge
  strangers, so its edges are dropped.
#}

with phone_email_pairs as (
    select phone, email from {{ ref('stg_ecommerce__customers') }} where phone is not null and email is not null
    union all
    select phone, email from {{ ref('stg_crm__contacts') }} where phone is not null and email is not null
),

blocked_phones as (
    select phone
    from phone_email_pairs
    group by phone
    having count(distinct email) > {{ var('identity_max_emails_per_phone') }}
),

order_owner as (
    -- who placed each order: logged-in account, else the guest email
    select
        order_id,
        case when account_id is not null then 'account_id:' || account_id
             else 'email:' || guest_email end as owner_node
    from {{ ref('stg_ecommerce__orders') }}
    where account_id is not null or guest_email is not null
),

edges as (
    -- ecommerce account ↔ email / phone
    select 'account_id:' || account_id as node_a, 'email:' || email as node_b, 'ecommerce_account' as edge_source
    from {{ ref('stg_ecommerce__customers') }} where email is not null
    union all
    select 'account_id:' || account_id, 'phone:' || phone, 'ecommerce_account'
    from {{ ref('stg_ecommerce__customers') }}
    where phone is not null and phone not in (select phone from blocked_phones)

    -- CRM contact ↔ email / phone
    union all
    select 'crm_contact_id:' || crm_contact_id, 'email:' || email, 'crm_contact'
    from {{ ref('stg_crm__contacts') }} where email is not null
    union all
    select 'crm_contact_id:' || crm_contact_id, 'phone:' || phone, 'crm_contact'
    from {{ ref('stg_crm__contacts') }}
    where phone is not null and phone not in (select phone from blocked_phones)

    -- device ↔ email when a visitor logs in or types their email at checkout
    union all
    select distinct 'anonymous_id:' || anonymous_id, 'email:' || user_email, 'web_identify'
    from {{ ref('stg_web__events') }}
    where event_type = 'identify' and user_email is not null

    -- device ↔ order owner via the checkout confirmation event
    union all
    select distinct 'anonymous_id:' || w.anonymous_id, o.owner_node, 'web_checkout'
    from {{ ref('stg_web__events') }} w
    join order_owner o on w.order_id = o.order_id
    where w.event_type = 'checkout_completed'

    -- identifiers seen on their own still become (single-node) profiles
    union all
    select distinct 'email:' || email, 'email:' || email, 'lead_capture'
    from {{ ref('stg_cdp__lead_captures') }} where email is not null
    union all
    select distinct 'email:' || email, 'email:' || email, 'esp'
    from {{ ref('stg_esp__email_events') }} where email is not null
    union all
    select distinct owner_node, owner_node, 'ecommerce_order' from order_owner
)

select distinct node_a, node_b, edge_source from edges
