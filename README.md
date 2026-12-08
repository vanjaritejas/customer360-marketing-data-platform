# Customer 360 Marketing Data Platform

A dbt project that turns messy, multi-source marketing data into **governed customer data products**: a unified Customer 360, audience segments, CLV and personalization features, multi-touch attribution, holdout-based incrementality, and consent-safe audience exports for ad platforms.

It runs entirely on a laptop with **DuckDB** (free, no account needed), and ships a **Snowflake** profile for the same models.

**[View the live results site →](https://vanjaritejas.github.io/customer360-marketing-data-platform/)** It has interactive charts of every result below, rebuilt by CI from the latest commit, plus a [browsable data catalog](https://vanjaritejas.github.io/customer360-marketing-data-platform/dbt-docs/index.html) with lineage.

[![dbt CI and project site](https://github.com/vanjaritejas/customer360-marketing-data-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/vanjaritejas/customer360-marketing-data-platform/actions/workflows/ci.yml)

```
raw sources (11)  →  staging  →  identity graph  →  Customer 360 / features  →  attribution / incrementality  →  consented activation exports
```

**At a glance** (default dataset: 4,000 synthetic people, 2 years of history)

| | |
|---|---|
| Raw rows ingested | ~580k across 11 sources |
| dbt models / data tests | 34 models + 1 seed / 98 tests, full build in ~2 s |
| Identity resolution vs. ground truth | **100% pairwise precision, 91.3% recall**, 0 over-merged profiles |
| Win-back holdout test | **+11.4 pts conversion lift** (18.3% vs 7.0%), 95% CI [6.6, 16.1], z = 3.63 |
| Consent compliance | 0 unconsented customers in any export, enforced by tests that rebuild consent independently |

---

## Why this project

Marketing teams need answers that span systems: *who is this customer across email, web, app, CRM and checkout? Which ads actually drove revenue? Who can we legally target?* Each source system holds part of the answer, under different identifiers. This project builds the shared, tested layer that sits between those systems and the marketers, ad platforms, and ML models that use them.

## Tech stack

| Tool | What it's used for here |
|---|---|
| **dbt Core 1.12** | 34 models across staging → intermediate → marts → activation → evaluation; incremental models, seeds, Jinja macros, generic and singular tests, source freshness SLAs, docs |
| **DuckDB** | Local warehouse; reads the raw CSV landing zone directly, so the project builds in seconds with no account |
| **SQL + Jinja** | Graph-based identity resolution, sessionization, 5 attribution models, a two-proportion z-test, adapter-dispatched cross-database macros |
| **Python** | Deterministic synthetic-data generator with ground truth (Faker), reverse-ETL dry run that writes Conversions-API payloads, results export for the site |
| **GitHub Actions** | CI on every push and PR: generate → build → test → freshness → activation dry run → ablation → publish the site and docs |
| **GitHub Pages** | Hosts the results site (vanilla HTML/SVG charts, no framework) and the static dbt docs catalog |
| **Snowflake** (ready) | Profile and dispatched macros for SHA-256, regex, epoch and casing; CI exercises DuckDB only |

## What it covers

| Capability | Where |
|---|---|
| Batch + incremental ELT from ecommerce, CRM, ESP, web/app, paid media, CDP sources | `models/staging`, `int_web__sessions` (incremental) |
| Identity resolution (email, phone, device, account, CRM id) | `models/intermediate/identity` |
| Customer 360: profile, history, engagement, consent, lifecycle, RFM, CLV | `dim_customer_360` |
| Feature-ready data for personalization and next-best-action | `customer_features` |
| Customer acquisition: lead → first purchase, welcome journey | `rpt_acquisition_funnel`, `rpt_welcome_journey` |
| Measurement: 5 multi-touch attribution models, ROAS/CPA | `fct_attribution`, `rpt_campaign_performance` |
| Incrementality testing (randomised holdout, z-test, CI) | `rpt_incrementality` |
| GTM activation: governed audiences, hashed exports, Conversions API payloads | `models/activation`, `scripts/activate.py` |
| Data quality: accuracy, completeness, freshness, identity match quality, consent | `tests/`, `_*.yml`, source freshness |
| Engineering practice: Git, CI/CD, docs as a data catalog | `.github/workflows/ci.yml`, `dbt docs` |

---

## Quickstart

```bash
git clone <this repo> && cd customer360
make setup      # virtualenv + dbt-duckdb
make all        # generate data → dbt build (models + tests) → freshness → activation dry run
make docs       # browse the data catalog and lineage graph at http://localhost:8080
make site       # build the results website and serve it at http://localhost:8765
```

Without `make`:

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python scripts/generate_data.py
.venv/bin/dbt build --profiles-dir .
```

Then query the warehouse directly:

```bash
.venv/bin/python -c "import duckdb; print(duckdb.connect('warehouse/customer360.duckdb').sql('select * from marts.rpt_incrementality'))"
```

---

## Architecture

```mermaid
flowchart LR
  subgraph Sources["Raw landing zone (data/raw)"]
    EC[ecommerce customers & orders]
    CRM[CRM contacts]
    ESP[email events]
    WEB[web/app events]
    ADS[ad spend]
    CDP[consent & leads]
    EXP[experiment assignments]
  end

  subgraph Staging
    STG[stg_*: type, normalise, de-duplicate]
  end

  subgraph Identity
    E[int_identity__edges] --> G[int_identity__graph] --> M[int_identity__customer_map]
  end

  subgraph Marts
    C360[dim_customer_360]
    F[customer_features]
    O[fct_orders / fct_sessions]
    A[fct_attribution]
    R[rpt_campaign_performance / rpt_incrementality / rpt_acquisition_funnel]
  end

  subgraph Activation
    AUD[audience_membership] --> X1[export_ads_audiences]
    AUD --> X2[export_esp_audiences]
    O --> X3[export_capi_conversions]
  end

  Sources --> STG --> E
  M --> O --> A --> R
  M --> C360 --> F --> AUD
  X1 & X3 --> P[scripts/activate.py → API payloads]
```

### Layers

- **Staging** (views): one model per source table. Casts types, normalises emails (lower/trim) and phones (last 10 digits), and de-duplicates retried order loads.
- **Intermediate**: sessionisation, the identity graph, and per-customer rollups (orders, engagement, consent, profile survivorship).
- **Marts**: the data products marketers and models use.
- **Activation**: audiences and the files that leave the warehouse. This is the strictest layer.
- **Evaluation**: scores identity resolution against ground truth.

---

## Key design decisions

### 1. Identity resolution as a graph

Every record that holds two identifiers creates an edge: an ecommerce account has an email and a phone, a login event ties a device to an email, a checkout ties a device to an order owner. The customer is the **connected component** of that graph.

Components are computed with **iterative min-label propagation**, unrolled in Jinja into one SQL statement. It needs no recursive CTEs, so the same SQL runs on DuckDB and Snowflake. `assert_identity_graph_converged` fails if the iteration count is too low for the graph's diameter.

**Guardrail against over-merging:** a phone linked to more than 3 distinct emails is treated as a placeholder (`000-000-0000`, `555-555-5555`) and its edges are dropped. The impact, measured:

| | Precision | Recall | Over-merged profiles |
|---|---|---|---|
| With junk-phone guardrail | **1.000** | 0.913 | 0 |
| Without it (`--vars '{identity_max_emails_per_phone: 100000}'`) | 0.737 | 0.913 | 4 profiles swallowing dozens of people |

Four bad phone numbers are enough to merge strangers into the same profile, which would send one person's order history to another person's ads. `assert_identity_resolution_quality` fails the build if precision drops below 0.98 or recall below 0.80.

The remaining 8.7% recall gap is mostly people who use a work email in the CRM and a personal email for shopping, with no phone in common. That gap is honest: no deterministic rule can link them, and probabilistic (name + zip) matching is a roadmap item.

### 2. Consent is enforced at the point data leaves

- Customer-level consent is **conservative**: granted only if one of the customer's emails is granted *and* none is revoked or denied. A missing record means no consent (opt-in).
- Ad platform exports contain **SHA-256 hashes only** (email, E.164 phone, external id), checked by the `is_sha256_hex` test.
- `assert_activation_exports_are_consented` **re-derives consent from the raw CDP log**, independently of the model logic, and fails on any exported customer without it. Removing the consent filter from the export makes it fail on 418 customers. I checked.

### 3. Attribution: five models side by side

Each completed order's touchpoints are the customer's sessions in the 30 days before it. Credit splits under first-touch, last-touch, linear, time-decay (7-day half-life), and position-based (40/20/40) models. Tests guarantee credit sums to 1 per order and model, and that attributed revenue reconciles to recognised revenue.

The model choice changes the story (2-year ROAS):

| Campaign | Spend | Last-touch ROAS | First-touch ROAS | Linear ROAS |
|---|---:|---:|---:|---:|
| Search - Brand | $9.6k | 37.8 | 28.1 | 31.4 |
| Search - Non-brand Ink & Toner | $19.6k | 6.6 | 7.7 | 7.2 |
| Social - Prospecting Lookalike | $15.9k | **2.3** | **7.0** | 5.0 |
| Social - Cart Retargeting | $5.8k | 24.3 | 17.6 | 21.2 |
| Display - Back to Business | $7.9k | **1.6** | **9.1** | 6.5 |
| Affiliate - Coupon Partners | $10.5k | 12.5 | 11.8 | 11.4 |

Last-touch makes upper-funnel prospecting and display look like money-losers and over-credits brand search and retargeting, which catch customers who were already coming back. Attribution still only shows *correlation*, which is why the project also measures incrementality.

### 4. Incrementality via a randomised holdout

A win-back email went to lapsed customers, with 20% randomly held out. `rpt_incrementality` compares 30-day conversion:

| Treatment | Holdout | Absolute lift | 95% CI | z |
|---|---|---|---|---|
| 18.3% (n=682) | 7.0% (n=172) | +11.4 pts | [+6.6, +16.1] | 3.63 |

That's about 77 incremental orders and about $26.8k incremental revenue. The holdout's 7% is what last-touch attribution would wrongly credit to the campaign.

`rpt_welcome_journey` is deliberately labelled *observational*: welcome-series recipients reorder at 14.1% vs 6.3%, but who receives it depends on consent, so the gap is not causal. That makes it a candidate for the next holdout test.

### 5. Incremental sessionisation that stays correct with late data

`int_web__sessions` is incremental with `delete+insert` keyed on **device** (`anonymous_id`), not session: any device with newly loaded events has all its sessions rebuilt. A late event can merge or split sessions, which session-keyed merges get wrong. I verified that an incremental run after injecting a late event produces a table identical (same row count and content hash) to a full refresh.

### 6. Portable SQL

The few dialect differences (SHA-256, regex, epoch, title case) live in adapter-dispatched macros in `macros/cross_db.sql`. Date maths uses dbt's cross-database macros.

---

## Data quality

98 tests run on every build. Highlights:

| Dimension | Check |
|---|---|
| Accuracy | order totals reconcile to line items; attributed revenue reconciles to recognised revenue; credit sums to 1 |
| Completeness | every order resolves to a customer; primary email present on every profile; key not-null/unique tests |
| Validity | accepted values for statuses, channels, lifecycle stages; ranges for scores, shares, spend |
| Freshness | `dbt source freshness` SLAs per source (warn 36h / error 72h; tuned for low-volume sources) |
| Identity matching | graph convergence; precision/recall floor against ground truth |
| Consent & privacy | independent consent re-check on every export; hashed-only identifiers in ad files |

## The synthetic data

`scripts/generate_data.py` simulates an office-supplies retailer (consumers and small businesses) and is deterministic (`--seed`). It is intentionally messy:

- mixed-case emails with stray whitespace, 6 phone formats, multiple devices per person
- personal vs. work emails, duplicate CRM contacts, placeholder phones
- orders loaded twice by a retried extract
- consent granted, denied and revoked over time; unsubscribes from the ESP
- realistic causal structure: email clicks and paid sessions drive orders, retargeting only reaches past visitors, the holdout group receives nothing

It also writes `_truth_identity.csv`, used only by the evaluation layer.

## Running on Snowflake

1. Create a free trial and load each `data/raw/*.csv` into `RAW.<table_name>`.
2. Export `SNOWFLAKE_ACCOUNT`, `SNOWFLAKE_USER`, `SNOWFLAKE_PASSWORD` (and optionally role, warehouse, database).
3. `pip install dbt-snowflake && dbt build --target snowflake --profiles-dir .`

The models use portable SQL and dispatched macros. Only the DuckDB target is exercised in CI.

## Limitations and roadmap

- **Customer id stability**: ids hash the smallest node in a component, so a new link between two components changes one id. Production needs an id-persistence table that carries forward the oldest id on merges.
- **CLV is a heuristic** (recent order rate × lifecycle survival × AOV × margin). Next: a BG/NBD + Gamma-Gamma model fitted in Python, with its output written back as a mart.
- **Phase 2**:
  - PySpark job (Databricks-ready) for clickstream sessionisation at scale
  - an AI agent that reads `manifest.json` and `catalog.json` to answer "what data do we have about X?", draft model docs, and explain failing tests
  - probabilistic identity matching
  - geo-holdout tests for paid media

## Project layout

```
models/
  staging/          11 source-aligned views + sources, freshness SLAs
  intermediate/     sessions (incremental), identity graph, customer rollups
  marts/            customer/ (360, features) and marketing/ (orders, sessions, attribution, reports)
  activation/       audiences and outbound exports
  evaluation/       identity resolution scoring
macros/             normalisation, channel grouping, cross-database helpers
seeds/              governed audience registry (definition, destination, consent, owner)
tests/              generic (range, sha256, row count) and singular business-rule tests
scripts/            data generator, activation dry run, site results export
site/               results website (HTML/CSS/JS); data/ and dbt-docs/ are generated by CI
```
