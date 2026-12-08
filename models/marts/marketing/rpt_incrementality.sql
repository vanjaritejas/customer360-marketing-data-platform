{#
  Holdout-test readout. Customers were randomised into treatment (got the
  campaign) and holdout (did not). Conversion = any completed order in the
  `measurement_days` after assignment. Uses a two-proportion z-test.
#}
{% set measurement_days = 30 %}

with assigned as (
    select a.experiment_id, a.campaign_id, a.variant, a.assigned_at, m.customer_id
    from {{ ref('stg_experiments__assignments') }} a
    join {{ ref('int_identity__customer_map') }} m on m.node = 'email:' || a.email
    qualify row_number() over (partition by a.experiment_id, m.customer_id order by a.assigned_at) = 1
),

outcomes as (
    select
        a.experiment_id, a.campaign_id, a.variant, a.customer_id,
        count(o.order_id) > 0                    as converted,
        coalesce(sum(o.recognized_revenue), 0)   as revenue
    from assigned a
    left join {{ ref('fct_orders') }} o
      on o.customer_id = a.customer_id
     and o.order_status = 'completed'
     and o.ordered_at > a.assigned_at
     and o.ordered_at <= {{ dbt.dateadd('day', measurement_days, 'a.assigned_at') }}
    group by 1, 2, 3, 4
),

by_variant as (
    select
        experiment_id, campaign_id,
        sum(case when variant = 'treatment' then 1 else 0 end)                     as n_treatment,
        sum(case when variant = 'holdout' then 1 else 0 end)                       as n_holdout,
        sum(case when variant = 'treatment' and converted then 1 else 0 end)       as conv_treatment,
        sum(case when variant = 'holdout' and converted then 1 else 0 end)         as conv_holdout,
        sum(case when variant = 'treatment' then revenue else 0 end)               as revenue_treatment,
        sum(case when variant = 'holdout' then revenue else 0 end)                 as revenue_holdout
    from outcomes
    group by 1, 2
),

rates as (
    select
        *,
        conv_treatment * 1.0 / n_treatment                       as cr_treatment,
        conv_holdout * 1.0 / n_holdout                           as cr_holdout,
        (conv_treatment + conv_holdout) * 1.0 / (n_treatment + n_holdout) as cr_pooled
    from by_variant
)

select
    experiment_id,
    campaign_id,
    {{ measurement_days }}                                       as measurement_days,
    n_treatment,
    n_holdout,
    conv_treatment,
    conv_holdout,
    cr_treatment,
    cr_holdout,
    cr_treatment - cr_holdout                                    as absolute_lift,
    (cr_treatment - cr_holdout) / nullif(cr_holdout, 0)          as relative_lift,
    (cr_treatment - cr_holdout)
        - 1.96 * sqrt(cr_treatment * (1 - cr_treatment) / n_treatment + cr_holdout * (1 - cr_holdout) / n_holdout) as absolute_lift_ci95_low,
    (cr_treatment - cr_holdout)
        + 1.96 * sqrt(cr_treatment * (1 - cr_treatment) / n_treatment + cr_holdout * (1 - cr_holdout) / n_holdout) as absolute_lift_ci95_high,
    (cr_treatment - cr_holdout)
        / nullif(sqrt(cr_pooled * (1 - cr_pooled) * (1.0 / n_treatment + 1.0 / n_holdout)), 0) as z_score,
    abs((cr_treatment - cr_holdout)
        / nullif(sqrt(cr_pooled * (1 - cr_pooled) * (1.0 / n_treatment + 1.0 / n_holdout)), 0)) > 1.96 as is_significant_95,
    (cr_treatment - cr_holdout) * n_treatment                    as incremental_conversions,
    (revenue_treatment / n_treatment - revenue_holdout / n_holdout) * n_treatment as incremental_revenue
from rates
