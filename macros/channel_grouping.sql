{# Default channel grouping from UTM parameters and referrer, like a web-analytics tool would. #}
{% macro channel_grouping(utm_medium, utm_source, referrer) -%}
    case
        when {{ utm_medium }} = 'cpc' then 'paid_search'
        when {{ utm_medium }} = 'paid_social' then 'paid_social'
        when {{ utm_medium }} = 'display' then 'display'
        when {{ utm_medium }} = 'affiliate' then 'affiliate'
        when {{ utm_medium }} = 'email' then 'email'
        when {{ referrer }} like '%google.%' or {{ referrer }} like '%bing.%' then 'organic_search'
        when {{ referrer }} is not null then 'referral'
        else 'direct'
    end
{%- endmacro %}
