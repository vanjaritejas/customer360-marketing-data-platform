PY ?= .venv/bin/python
DBT ?= .venv/bin/dbt --no-version-check
DBT_ARGS = --profiles-dir .

.PHONY: setup data build test freshness activate docs site all clean

setup:            ## create the virtualenv and install dependencies
	python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt

data:             ## generate the synthetic raw data into data/raw
	$(PY) scripts/generate_data.py

build:            ## build every model and run every test
	$(DBT) build $(DBT_ARGS)

freshness:        ## check source freshness SLAs
	$(DBT) source freshness $(DBT_ARGS)

activate:         ## write dry-run ad platform payloads to out/activation
	$(PY) scripts/activate.py

docs:             ## generate and serve the dbt docs site (data catalog + lineage)
	$(DBT) docs generate $(DBT_ARGS) && $(DBT) docs serve $(DBT_ARGS)

site:             ## build the project website into site/ and serve it at http://localhost:8765
	$(DBT) run $(DBT_ARGS) --target ablation -s +eval_identity_resolution --vars '{identity_max_emails_per_phone: 100000}'
	$(DBT) build $(DBT_ARGS)
	$(PY) scripts/export_site_data.py
	$(DBT) docs generate --static $(DBT_ARGS) && mkdir -p site/dbt-docs && cp target/static_index.html site/dbt-docs/index.html
	python3 -m http.server 8765 --directory site

all: data build freshness activate

clean:
	rm -rf target logs warehouse/*.duckdb* out data/raw
