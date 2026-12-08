#!/usr/bin/env python3
"""Export headline results from the warehouse to site/data/results.json.

The project website reads only this file, so every number on the page comes
from the latest dbt build. Run after `dbt build` (and optionally the ablation
build, see the Makefile `site` target).
"""
from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "site" / "data" / "results.json"


def rows(con, sql):
    rel = con.sql(sql)
    cols = rel.columns
    return [dict(zip(cols, [float(v) if hasattr(v, "as_tuple") else v for v in r])) for r in rel.fetchall()]


def one(con, sql):
    r = rows(con, sql)
    return r[0] if r else None


def build_summary():
    path = ROOT / "target" / "run_results.json"
    manifest_path = ROOT / "target" / "manifest.json"
    if not path.exists():
        return None
    results = json.loads(path.read_text())
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {"nodes": {}}
    by_type: dict[str, dict] = {}
    singular = []
    for r in results["results"]:
        kind = r["unique_id"].split(".")[0]
        bucket = by_type.setdefault(kind, {"total": 0, "pass": 0})
        bucket["total"] += 1
        bucket["pass"] += r["status"] in ("pass", "success")
        node = manifest["nodes"].get(r["unique_id"], {})
        if kind == "test" and "singular" in node.get("original_file_path", ""):
            singular.append({"name": node.get("name"), "status": r["status"]})
    return {
        "models": by_type.get("model", {}), "tests": by_type.get("test", {}), "seeds": by_type.get("seed", {}),
        "elapsed_seconds": round(results.get("elapsed_time", 0), 2),
        "dbt_version": results["metadata"].get("dbt_version"),
        "singular_tests": sorted(singular, key=lambda x: x["name"]),
    }


def main():
    con = duckdb.connect(str(ROOT / "warehouse" / "customer360.duckdb"), read_only=True)
    raw_dir = ROOT / "data" / "raw"
    volumes = []
    for f in sorted(raw_dir.glob("*.csv")):
        if f.name.startswith("_"):
            continue
        n = con.sql(f"select count(*) from read_csv('{f}', header = true, all_varchar = true)").fetchall()[0][0]
        volumes.append({"source": f.stem, "rows": n})

    identity = one(con, "select * from evaluation.eval_identity_resolution")
    ablation = None
    ablation_db = ROOT / "warehouse" / "ablation.duckdb"
    if ablation_db.exists():
        acon = duckdb.connect(str(ablation_db), read_only=True)
        ablation = one(acon, "select * from evaluation.eval_identity_resolution")

    data = {
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "git_sha": os.environ.get("GITHUB_SHA", "")[:7] or None,
        "as_of_date": str(con.sql("select max(cast(ordered_at as date)) from marts.fct_orders").fetchall()[0][0]),
        "volumes": volumes,
        "build": build_summary(),
        "identity": {"with_guardrail": identity, "without_guardrail": ablation},
        "customers": one(con, """
            select count(*) as customers,
                   sum(case when lifetime_orders is not null then 1 else 0 end) as buyers,
                   sum(case when has_email_consent then 1 else 0 end) as email_consented,
                   sum(case when has_ads_consent then 1 else 0 end) as ads_consented,
                   sum(lifetime_revenue) as lifetime_revenue
            from marts.dim_customer_360"""),
        "lifecycle": rows(con, """
            select lifecycle_stage as label, count(*) as customers, avg(predicted_clv_12m) as avg_clv
            from marts.dim_customer_360 group by 1
            order by case lifecycle_stage when 'prospect' then 0 when 'new' then 1 when 'active' then 2
                     when 'at_risk' then 3 else 4 end"""),
        "rfm": rows(con, """
            select rfm_segment as label, count(*) as customers, avg(lifetime_revenue) as avg_revenue
            from marts.dim_customer_360 where rfm_segment != 'prospect' group by 1 order by 2 desc"""),
        "roas": rows(con, """
            select campaign_id, campaign_name, channel, attribution_model,
                   sum(spend) as spend, sum(attributed_revenue) as revenue,
                   sum(attributed_revenue) / nullif(sum(spend), 0) as roas
            from marts.rpt_campaign_performance
            where channel != 'email'
            group by 1, 2, 3, 4 order by 1, 4"""),
        "channel_share": rows(con, """
            select attribution_model, channel, revenue_share
            from marts.rpt_channel_attribution_comparison order by 1, 3 desc"""),
        "incrementality": one(con, "select * from marts.rpt_incrementality"),
        "welcome": rows(con, """
            select received_welcome_series, sum(new_customers) as new_customers,
                   sum(second_order_30d) * 1.0 / sum(new_customers) as second_order_rate
            from marts.rpt_welcome_journey group by 1 order by 1 desc"""),
        "acquisition": rows(con, """
            select lead_source, sum(net_new_leads) as leads, sum(converted_30d) as converted_30d,
                   sum(converted_30d) * 1.0 / nullif(sum(net_new_leads), 0) as conversion_rate_30d
            from marts.rpt_acquisition_funnel group by 1 order by 4 desc"""),
        "audiences": rows(con, """
            select audience_name, destination, count(*) as members,
                   sum(case when is_activatable then 1 else 0 end) as activatable
            from activation.audience_membership group by 1, 2 order by 3 desc"""),
        "exports": one(con, """
            select (select count(*) from activation.export_ads_audiences) as ads_rows,
                   (select count(*) from activation.export_esp_audiences) as esp_rows,
                   (select count(*) from activation.export_capi_conversions) as capi_events"""),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, indent=2, default=str))
    print(f"wrote {OUT.relative_to(ROOT)} ({OUT.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
