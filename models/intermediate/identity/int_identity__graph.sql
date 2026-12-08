{#
  Connected components over the identity graph using iterative min-label
  propagation: every node starts labelled with itself, and on each pass takes
  the smallest label among its neighbours. After `identity_max_iterations`
  passes every node in a component shares the component's smallest node id.

  The loop is unrolled with Jinja so it runs as one portable SQL statement
  (no recursive CTEs). The test `assert_identity_graph_converged` fails if the
  iteration count was too low for the graph's diameter.
#}
{% set n = var('identity_max_iterations') %}

with undirected as (
    select node_a as src, node_b as dst from {{ ref('int_identity__edges') }}
    union
    select node_b, node_a from {{ ref('int_identity__edges') }}
    union
    select node_a, node_a from {{ ref('int_identity__edges') }}
    union
    select node_b, node_b from {{ ref('int_identity__edges') }}
),

label_0 as (
    select src as node, min(dst) as label
    from undirected
    group by src
),

{% for i in range(1, n + 1) %}
label_{{ i }} as (
    select u.src as node, min(l.label) as label
    from undirected u
    join label_{{ i - 1 }} l on u.dst = l.node
    group by u.src
){{ "," if not loop.last }}
{% endfor %}

select
    node,
    split_part(node, ':', 1)                                    as identifier_type,
    substr(node, length(split_part(node, ':', 1)) + 2)          as identifier_value,
    label                                                       as component_label
from label_{{ n }}
