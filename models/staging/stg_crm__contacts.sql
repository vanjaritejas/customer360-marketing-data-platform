-- One row per CRM contact record. Duplicate contacts are kept here (they are
-- separate CRM ids) and merged later by identity resolution.
select
    crm_contact_id,
    {{ normalize_email('email') }}          as email,
    {{ normalize_phone('phone') }}          as phone,
    {{ proper_case("trim(first_name)") }}               as first_name,
    {{ proper_case("trim(last_name)") }}                as last_name,
    nullif(trim(company_name), '')          as company_name,
    account_type,
    loyalty_tier,
    cast(updated_at as timestamp)           as updated_at,
    cast(_loaded_at as timestamp)           as _loaded_at
from {{ source('raw', 'crm_contacts') }}
