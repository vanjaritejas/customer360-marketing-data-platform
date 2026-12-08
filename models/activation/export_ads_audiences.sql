{#
  Audience upload file for ad platforms (Meta / Google Customer Match style).
  Only consented customers; identifiers are normalised then SHA-256 hashed,
  no plaintext PII leaves the warehouse. Phone hashed in E.164 digits (1 + 10 digits).
#}
select
    a.audience_name,
    a.destination,
    {{ sha256('c.primary_email') }}                                         as email_sha256,
    case when c.primary_phone is not null
         then {{ sha256("'1' || c.primary_phone") }} end                   as phone_sha256,
    {{ sha256('c.customer_id') }}                                           as external_id_sha256,
    {{ as_of_date() }}                                                      as export_date
from {{ ref('audience_membership') }} a
join {{ ref('dim_customer_360') }} c on a.customer_id = c.customer_id
where a.destination != 'esp'
  and a.is_activatable
  and c.primary_email is not null
