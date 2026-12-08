{# Small adapter-dispatched helpers for the few functions that differ between DuckDB and Snowflake. #}

{% macro sha256(expr) -%}{{ return(adapter.dispatch('sha256', 'customer360')(expr)) }}{%- endmacro %}
{% macro default__sha256(expr) -%}sha256({{ expr }}){%- endmacro %}
{% macro snowflake__sha256(expr) -%}sha2({{ expr }}, 256){%- endmacro %}

{% macro digits_only(expr) -%}{{ return(adapter.dispatch('digits_only', 'customer360')(expr)) }}{%- endmacro %}
{% macro default__digits_only(expr) -%}regexp_replace({{ expr }}, '[^0-9]', '', 'g'){%- endmacro %}
{% macro snowflake__digits_only(expr) -%}regexp_replace({{ expr }}, '[^0-9]', ''){%- endmacro %}

{% macro epoch_seconds(expr) -%}{{ return(adapter.dispatch('epoch_seconds', 'customer360')(expr)) }}{%- endmacro %}
{% macro default__epoch_seconds(expr) -%}cast(epoch({{ expr }}) as bigint){%- endmacro %}
{% macro snowflake__epoch_seconds(expr) -%}date_part(epoch_second, {{ expr }}){%- endmacro %}

{# Title-case a single-word name: "JOHN" -> "John". #}
{% macro proper_case(expr) -%}{{ return(adapter.dispatch('proper_case', 'customer360')(expr)) }}{%- endmacro %}
{% macro default__proper_case(expr) -%}(upper(left({{ expr }}, 1)) || lower(substr({{ expr }}, 2))){%- endmacro %}
{% macro snowflake__proper_case(expr) -%}initcap({{ expr }}){%- endmacro %}

{% macro regex_match(expr, pattern) -%}{{ return(adapter.dispatch('regex_match', 'customer360')(expr, pattern)) }}{%- endmacro %}
{% macro default__regex_match(expr, pattern) -%}regexp_matches({{ expr }}, '{{ pattern }}'){%- endmacro %}
{% macro snowflake__regex_match(expr, pattern) -%}regexp_like({{ expr }}, '{{ pattern }}'){%- endmacro %}
