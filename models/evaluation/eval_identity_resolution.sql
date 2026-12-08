{#
  Scores identity resolution against the synthetic ground truth with
  pairwise precision / recall over identifiers present in the graph:
    precision = share of identifier pairs we merged that truly belong to one person
    recall    = share of true same-person pairs we managed to merge
#}
with truth as (
    select
        identifier_type || ':' ||
        case identifier_type
            when 'email' then {{ normalize_email('identifier_value') }}
            when 'phone' then {{ normalize_phone('identifier_value') }}
            else identifier_value
        end                                       as node,
        cast(person_id as integer)                as person_id
    from {{ source('raw', '_truth_identity') }}
),

joined as (
    select m.node, m.identifier_type, m.customer_id, t.person_id
    from {{ ref('int_identity__customer_map') }} m
    join truth t on m.node = t.node
),

cluster_person as (select customer_id, person_id, count(*) as n from joined group by 1, 2),
clusters as (select customer_id, count(*) as n, count(distinct person_id) as persons from joined group by 1),
persons as (select person_id, count(*) as n, count(distinct customer_id) as customers from joined group by 1),

pairs as (
    select
        (select sum(n * (n - 1) / 2) from cluster_person) as true_positive_pairs,
        (select sum(n * (n - 1) / 2) from clusters)       as predicted_pairs,
        (select sum(n * (n - 1) / 2) from persons)        as true_pairs
)

select
    (select count(*) from {{ ref('int_identity__customer_map') }})            as graph_nodes,
    (select count(*) from joined)                                             as evaluated_nodes,
    (select count(*) from clusters)                                           as resolved_customers,
    (select count(*) from persons)                                            as true_persons,
    (select count(*) from clusters where persons > 1)                         as over_merged_customers,
    (select count(*) from persons where customers > 1)                        as split_persons,
    p.true_positive_pairs * 1.0 / nullif(p.predicted_pairs, 0)                as pairwise_precision,
    p.true_positive_pairs * 1.0 / nullif(p.true_pairs, 0)                     as pairwise_recall,
    {{ var('identity_max_emails_per_phone') }}                                as phone_email_cardinality_limit
from pairs p
