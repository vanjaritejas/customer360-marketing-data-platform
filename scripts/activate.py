#!/usr/bin/env python3
"""Reverse-ETL step: turn the activation exports into platform API payloads.

Reads the governed export tables from the warehouse and writes request bodies
shaped like the Meta Custom Audiences and Conversions APIs to out/activation/.
It is a dry run: nothing is sent over the network. A real deployment would
POST each file with an access token from a secret store, or hand the same
tables to a CDP / reverse-ETL connector (Hightouch, Census, Segment).

Usage:
    python scripts/activate.py [--warehouse warehouse/customer360.duckdb]
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

import duckdb

BATCH_SIZE = 10_000  # Meta's per-request limit for audience uploads


def batches(rows, size):
    for i in range(0, len(rows), size):
        yield i // size, rows[i:i + size]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = Path(__file__).resolve().parent.parent
    ap.add_argument("--warehouse", type=Path, default=root / "warehouse" / "customer360.duckdb")
    ap.add_argument("--out", type=Path, default=root / "out" / "activation")
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(str(args.warehouse), read_only=True)
    manifest = []

    # 1. Custom audience uploads, one file per audience and batch
    audiences = con.sql("""
        select audience_name, destination, email_sha256, phone_sha256, external_id_sha256
        from activation.export_ads_audiences order by audience_name, external_id_sha256
    """).fetchall()
    by_audience: dict[str, list] = {}
    for name, dest, em, ph, ext in audiences:
        by_audience.setdefault(name, []).append([em, ph or "", ext])
    for name, rows in by_audience.items():
        for n, chunk in batches(rows, BATCH_SIZE):
            body = {"payload": {"schema": ["EMAIL_SHA256", "PHONE_SHA256", "EXTERN_ID"], "data": chunk},
                    "session": {"session_id": int(hashlib.sha256(name.encode()).hexdigest()[:8], 16),
                                "batch_seq": n + 1, "last_batch_flag": (n + 1) * BATCH_SIZE >= len(rows)}}
            path = args.out / f"audience__{name}__{n + 1:03d}.json"
            path.write_text(json.dumps(body, indent=2))
            manifest.append({"file": path.name, "type": "custom_audience", "audience": name, "rows": len(chunk)})

    # 2. Server-side conversions
    events = con.sql("""
        select event_name, event_time, event_id, action_source, em, ph, external_id, value, currency
        from activation.export_capi_conversions order by event_time
    """).fetchall()
    data = [{
        "event_name": e[0], "event_time": int(e[1]), "event_id": e[2], "action_source": e[3],
        "user_data": {"em": [e[4]], **({"ph": [e[5]]} if e[5] else {}), "external_id": [e[6]]},
        "custom_data": {"value": float(e[7]), "currency": e[8]},
    } for e in events]
    for n, chunk in batches(data, 1000):  # CAPI accepts up to 1,000 events per request
        path = args.out / f"capi_purchases__{n + 1:03d}.json"
        path.write_text(json.dumps({"data": chunk}, indent=2))
        manifest.append({"file": path.name, "type": "conversions_api", "rows": len(chunk)})

    (args.out / "manifest.json").write_text(json.dumps(manifest, indent=2))
    for m in manifest:
        print(f"  {m['file']:<48} {m['rows']:>6} rows")
    print(f"Dry run complete: {len(manifest)} payload files in {args.out} (nothing was sent).")


if __name__ == "__main__":
    main()
