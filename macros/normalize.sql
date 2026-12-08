{# Identifier normalisation shared by every source so identities can be matched. #}

{% macro normalize_email(expr) -%}
    nullif(lower(trim({{ expr }})), '')
{%- endmacro %}

{# Keep the last 10 digits of a North American number; anything shorter is not a usable phone. #}
{% macro normalize_phone(expr) -%}
    case when length({{ digits_only(expr) }}) >= 10
         then right({{ digits_only(expr) }}, 10) end
{%- endmacro %}

{% macro as_of_date() -%}
    cast('{{ var("as_of_date") }}' as date)
{%- endmacro %}
