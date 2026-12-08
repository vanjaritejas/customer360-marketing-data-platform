-- Identifier → customer_id lookup used by every downstream model.
select
    node,
    identifier_type,
    identifier_value,
    {{ dbt.hash('component_label') }}   as customer_id
from {{ ref('int_identity__graph') }}
