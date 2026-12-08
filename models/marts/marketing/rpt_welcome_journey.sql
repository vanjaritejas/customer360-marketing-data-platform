-- Did new customers who received the welcome series come back for a second order more often?
-- Observational (not randomised): consent status decides who gets the emails.
with new_customers as (
    select customer_id, first_order_at
    from {{ ref('dim_customer_360') }}
    where first_order_at >= {{ dbt.dateadd('day', -365, as_of_date()) }}
      and first_order_at <  {{ dbt.dateadd('day', -30, as_of_date()) }}   -- cohort has a full 30 days
),

welcome as (
    select
        m.customer_id,
        sum(case when e.event_type = 'send' then 1 else 0 end)  as welcome_sends,
        sum(case when e.event_type = 'open' then 1 else 0 end)  as welcome_opens,
        sum(case when e.event_type = 'click' then 1 else 0 end) as welcome_clicks
    from {{ ref('stg_esp__email_events') }} e
    join {{ ref('int_identity__customer_map') }} m on m.node = 'email:' || e.email
    where e.campaign_id = 'E002'
    group by 1
),

second_order as (
    select n.customer_id, count(o.order_id) > 0 as has_second_order_30d
    from new_customers n
    left join {{ ref('fct_orders') }} o
      on o.customer_id = n.customer_id
     and o.order_status = 'completed'
     and o.ordered_at > n.first_order_at
     and o.ordered_at <= {{ dbt.dateadd('day', 30, 'n.first_order_at') }}
    group by 1
)

select
    {{ dbt.date_trunc('month', 'n.first_order_at') }}           as cohort_month,
    coalesce(w.welcome_sends, 0) > 0                            as received_welcome_series,
    count(*)                                                    as new_customers,
    sum(case when w.welcome_opens > 0 then 1 else 0 end)        as opened_welcome,
    sum(case when w.welcome_clicks > 0 then 1 else 0 end)       as clicked_welcome,
    sum(case when s.has_second_order_30d then 1 else 0 end)     as second_order_30d,
    avg(case when s.has_second_order_30d then 1.0 else 0.0 end) as second_order_rate_30d
from new_customers n
join second_order s on n.customer_id = s.customer_id
left join welcome w on n.customer_id = w.customer_id
group by 1, 2
