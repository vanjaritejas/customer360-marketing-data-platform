select e.customer_id
from {{ ref('export_esp_audiences') }} e
join {{ ref('dim_customer_360') }} c on e.customer_id = c.customer_id
where not c.has_email_consent
