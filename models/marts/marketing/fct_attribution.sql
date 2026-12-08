{#
  Multi-touch attribution. For every completed order, the customer's sessions
  in the `attribution_lookback_days` before the order are its touchpoints.
  Each model splits one unit of credit across them:

    first_touch      100% to the first touchpoint
    last_touch       100% to the last touchpoint (the converting session)
    linear           equal split
    time_decay       weight 0.5 ^ (days before order / half-life), normalised
    position_based   40% first, 40% last, 20% shared by the middle (U-shaped)

  Orders with no observed touchpoint get one 'unattributed' row per model.
  One row per order x model x touchpoint; credit sums to 1 per order x model.
#}
{% set models = ['first_touch', 'last_touch', 'linear', 'time_decay', 'position_based'] %}

with orders as (
    select order_id, customer_id, ordered_at, recognized_revenue
    from {{ ref('fct_orders') }}
    where order_status = 'completed' and customer_id is not null
),

touches as (
    select
        o.order_id,
        o.customer_id,
        o.ordered_at,
        o.recognized_revenue,
        s.session_id,
        s.session_started_at,
        s.channel,
        s.campaign_id,
        {{ dbt.datediff('s.session_started_at', 'o.ordered_at', 'second') }} / 86400.0 as days_before_order
    from orders o
    join {{ ref('fct_sessions') }} s
      on s.customer_id = o.customer_id
     and s.session_started_at <= o.ordered_at
     and s.session_started_at >= {{ dbt.dateadd('day', -1 * var('attribution_lookback_days'), 'o.ordered_at') }}
),

ranked as (
    select
        *,
        row_number() over (partition by order_id order by session_started_at, session_id)           as touch_asc,
        row_number() over (partition by order_id order by session_started_at desc, session_id desc)  as touch_desc,
        count(*) over (partition by order_id)                                                        as touch_count,
        power(0.5, days_before_order / {{ var('time_decay_half_life_days') }})                       as decay_weight
    from touches
),

weighted as (
    select
        *,
        case when touch_asc = 1 then 1.0 else 0.0 end   as w_first_touch,
        case when touch_desc = 1 then 1.0 else 0.0 end  as w_last_touch,
        1.0 / touch_count                               as w_linear,
        decay_weight / sum(decay_weight) over (partition by order_id) as w_time_decay,
        case
            when touch_count = 1 then 1.0
            when touch_count = 2 then 0.5
            when touch_asc = 1 or touch_desc = 1 then 0.4
            else 0.2 / (touch_count - 2)
        end                                             as w_position_based
    from ranked
),

attributed as (
    {% for m in models %}
    select
        order_id, customer_id, ordered_at, '{{ m }}' as attribution_model,
        session_id, channel, campaign_id, touch_asc as touch_position, touch_count,
        w_{{ m }} as credit,
        w_{{ m }} * recognized_revenue as attributed_revenue
    from weighted
    where w_{{ m }} > 0
    {{ "union all" if not loop.last }}
    {% endfor %}
),

unattributed as (
    {% for m in models %}
    select
        o.order_id, o.customer_id, o.ordered_at, '{{ m }}' as attribution_model,
        cast(null as varchar) as session_id, 'unattributed' as channel, cast(null as varchar) as campaign_id,
        0 as touch_position, 0 as touch_count, 1.0 as credit, o.recognized_revenue as attributed_revenue
    from orders o
    where o.order_id not in (select order_id from touches)
    {{ "union all" if not loop.last }}
    {% endfor %}
)

select * from attributed
union all
select * from unattributed
