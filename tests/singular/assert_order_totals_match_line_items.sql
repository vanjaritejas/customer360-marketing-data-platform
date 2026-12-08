-- fct_orders must reconcile to the raw line items (catches fan-out from duplicate order rows).
with lines as (select sum(net_amount) as net from {{ ref('stg_ecommerce__order_items') }}),
     orders as (select sum(net_amount) as net from {{ ref('fct_orders') }})
select lines.net, orders.net
from lines, orders
where abs(lines.net - orders.net) > 0.01
