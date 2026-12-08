with email as (
    select
        m.customer_id,
        sum(case when e.event_type = 'send'  then 1 else 0 end) as email_sends_90d,
        sum(case when e.event_type = 'open'  then 1 else 0 end) as email_opens_90d,
        sum(case when e.event_type = 'click' then 1 else 0 end) as email_clicks_90d
    from {{ ref('stg_esp__email_events') }} e
    join {{ ref('int_identity__customer_map') }} m on m.node = 'email:' || e.email
    where e.event_at >= {{ dbt.dateadd('day', -90, as_of_date()) }}
    group by 1
),

web as (
    select
        customer_id,
        sum(case when session_started_at >= {{ dbt.dateadd('day', -30, as_of_date()) }} then 1 else 0 end) as sessions_30d,
        max(session_started_at)                                                                      as last_seen_at,
        max(case when has_add_to_cart then session_started_at end)                                   as last_cart_add_at,
        max(case when has_order then session_started_at end)                                         as last_order_session_at
    from {{ ref('fct_sessions') }}
    where customer_id is not null
    group by 1
)

select
    coalesce(e.customer_id, w.customer_id)              as customer_id,
    coalesce(e.email_sends_90d, 0)                      as email_sends_90d,
    coalesce(e.email_opens_90d, 0)                      as email_opens_90d,
    coalesce(e.email_clicks_90d, 0)                     as email_clicks_90d,
    coalesce(w.sessions_30d, 0)                         as sessions_30d,
    w.last_seen_at,
    w.last_cart_add_at,
    -- added to cart in the last 7 days and has not ordered since
    coalesce(
        w.last_cart_add_at >= {{ dbt.dateadd('day', -7, as_of_date()) }}
        and (w.last_order_session_at is null or w.last_order_session_at < w.last_cart_add_at),
        false)                                          as is_cart_abandoner_7d
from email e
full outer join web w on e.customer_id = w.customer_id
