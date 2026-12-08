-- Audience sync to the email service provider. The ESP is a processor, so it
-- receives the plaintext email, but only for customers with email consent.
select
    a.audience_name,
    c.customer_id,
    c.primary_email                 as email,
    c.first_name,
    f.baseline_next_best_action,
    {{ as_of_date() }}              as export_date
from {{ ref('audience_membership') }} a
join {{ ref('dim_customer_360') }} c on a.customer_id = c.customer_id
left join {{ ref('customer_features') }} f on a.customer_id = f.customer_id
where a.destination = 'esp'
  and a.is_activatable
  and c.primary_email is not null
