{# Fails for any value that is not a 64-char lowercase hex digest, i.e. plaintext PII leaking into an export. #}
{% test is_sha256_hex(model, column_name) %}
select {{ column_name }}
from {{ model }}
where {{ column_name }} is not null
  and not {{ regex_match(column_name, '^[0-9a-f]{64}$') }}
{% endtest %}
