-- If any edge still joins two different labels, label propagation needed more iterations.
select e.node_a, e.node_b, a.component_label as label_a, b.component_label as label_b
from {{ ref('int_identity__edges') }} e
join {{ ref('int_identity__graph') }} a on e.node_a = a.node
join {{ ref('int_identity__graph') }} b on e.node_b = b.node
where a.component_label != b.component_label
