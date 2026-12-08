{#
  Sessionise clickstream: a new session starts after `session_timeout_minutes` of inactivity.

  Incremental strategy: when new events land for a device (anonymous_id), all
  of that device's sessions are rebuilt and replaced (delete+insert keyed on
  anonymous_id). That keeps late-arriving events correct without rescanning
  devices that had no new activity.
#}
{{ config(
    materialized = 'incremental',
    unique_key = 'anonymous_id',
    incremental_strategy = 'delete+insert'
) }}

with events as (
    select * from {{ ref('stg_web__events') }}
    {% if is_incremental() %}
    where anonymous_id in (
        select distinct anonymous_id
        from {{ ref('stg_web__events') }}
        where _loaded_at > (select max(max_loaded_at) from {{ this }})
    )
    {% endif %}
),

flagged as (
    select
        *,
        case
            when lag(event_at) over (partition by anonymous_id order by event_at, event_id) is null then 1
            when {{ dbt.datediff('lag(event_at) over (partition by anonymous_id order by event_at, event_id)', 'event_at', 'minute') }}
                 > {{ var('session_timeout_minutes') }} then 1
            else 0
        end as is_session_start
    from events
),

numbered as (
    select
        *,
        sum(is_session_start) over (
            partition by anonymous_id order by event_at, event_id
            rows between unbounded preceding and current row
        ) as session_number,
        row_number() over (partition by anonymous_id order by event_at, event_id) as event_seq
    from flagged
),

landing as (
    select * from (
        select
            *,
            row_number() over (partition by anonymous_id, session_number order by event_at, event_id) as rn
        from numbered
    ) where rn = 1
),

aggregated as (
    select
        anonymous_id,
        session_number,
        min(event_at)                                                   as session_started_at,
        max(event_at)                                                   as session_ended_at,
        count(*)                                                        as event_count,
        sum(case when event_type = 'page_view' then 1 else 0 end)       as page_views,
        sum(case when event_type = 'product_view' then 1 else 0 end)    as product_views,
        max(case when event_type = 'add_to_cart' then 1 else 0 end) = 1 as has_add_to_cart,
        max(order_id)                                                   as order_id,
        max(_loaded_at)                                                 as max_loaded_at
    from numbered
    group by anonymous_id, session_number
)

select
    {{ dbt.hash("a.anonymous_id || '|' || cast(a.session_started_at as varchar)") }} as session_id,
    a.anonymous_id,
    a.session_started_at,
    a.session_ended_at,
    a.event_count,
    a.page_views,
    a.product_views,
    a.has_add_to_cart,
    a.order_id,
    a.order_id is not null                                              as has_order,
    l.device_type,
    l.page_path                                                         as landing_page,
    l.utm_source,
    l.utm_medium,
    l.utm_campaign,
    l.referrer,
    {{ channel_grouping('l.utm_medium', 'l.utm_source', 'l.referrer') }} as channel,
    a.max_loaded_at
from aggregated a
join landing l
  on a.anonymous_id = l.anonymous_id
 and a.session_number = l.session_number
