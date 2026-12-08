PY ?= .venv/bin/python
DBT ?= .venv/bin/dbt --no-version-check
DBT_ARGS = --profiles-dir .

.PHONY: setup data build test freshness activate docs all clean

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

all: data build freshness activate

clean:
	rm -rf target logs warehouse/*.duckdb* out data/raw
