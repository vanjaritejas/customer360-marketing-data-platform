with source as (
    select * from {{ source('raw', 'ecommerce_customers') }}
)

select
    account_id,
    {{ normalize_email('email') }}          as email,
    {{ normalize_phone('phone') }}          as phone,
    {{ proper_case("trim(first_name)") }}               as first_name,
    {{ proper_case("trim(last_name)") }}                as last_name,
    zip_code,
    cast(created_at as timestamp)           as created_at,
    cast(_loaded_at as timestamp)           as _loaded_at
from source
qualify row_number() over (partition by account_id order by _loaded_at desc) = 1
