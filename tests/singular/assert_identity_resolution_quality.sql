-- Guardrail on match quality against ground truth: fail the build if a change
-- to matching rules makes precision or recall drop below the agreed floor.
select *
from {{ ref('eval_identity_resolution') }}
where pairwise_precision < {{ var('identity_min_precision') }}
   or pairwise_recall    < {{ var('identity_min_recall') }}
