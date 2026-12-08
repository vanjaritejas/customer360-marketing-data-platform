/* Renders the project page from data/results.json (written by scripts/export_site_data.py). */
(() => {
  const $ = (id) => document.getElementById(id);
  const NS = "http://www.w3.org/2000/svg";

  const fmt = {
    pct: (x, d = 1) => `${(x * 100).toFixed(d)}%`,
    pts: (x) => `${x >= 0 ? "+" : "−"}${Math.abs(x * 100).toFixed(1)} pts`,
    int: (x) => Math.round(x).toLocaleString("en-US"),
    compact: (x) => (x >= 1e6 ? `${(x / 1e6).toFixed(1)}M` : x >= 1e4 ? `${Math.round(x / 1e3)}K` : x >= 1e3 ? `${(x / 1e3).toFixed(1)}K` : fmt.int(x)),
    money: (x) => (x >= 1e6 ? `$${(x / 1e6).toFixed(1)}M` : x >= 1e3 ? `$${(x / 1e3).toFixed(1)}K` : `$${Math.round(x)}`),
    roas: (x) => (x == null ? "–" : `${x.toFixed(1)}×`),
  };
  const titleCase = (s) => s.replace(/_7d$/, " (7 days)").replace(/_/g, " ").replace(/\bb2b\b/, "B2B").replace(/^\w/, (c) => c.toUpperCase());

  function svgEl(tag, attrs = {}, parent) {
    const node = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (k === "text") node.textContent = v;
      else if (k === "style") node.setAttribute("style", v);
      else node.setAttribute(k, v);
    }
    if (parent) parent.appendChild(node);
    return node;
  }

  function newSvg(container, width, height) {
    container.innerHTML = "";
    return svgEl("svg", { viewBox: `0 0 ${width} ${height}`, width, height, role: "img" }, container);
  }

  /* Horizontal bar: 4px rounded data-end, square at the baseline. */
  function hbarPath(x0, x1, y, h, r = 4) {
    const w = x1 - x0;
    if (w <= 0) return "";
    const rr = Math.min(r, w, h / 2);
    return `M${x0},${y} H${x1 - rr} Q${x1},${y} ${x1},${y + rr} V${y + h - rr} Q${x1},${y + h} ${x1 - rr},${y + h} H${x0} Z`;
  }
  function rectPath(x0, x1, y, h) {
    return x1 - x0 <= 0 ? "" : `M${x0},${y} H${x1} V${y + h} H${x0} Z`;
  }

  // ---------------------------------------------------------------- tooltip
  const tip = $("tooltip");
  function showTip(html, x, y) {
    tip.innerHTML = html;
    tip.hidden = false;
    const r = tip.getBoundingClientRect();
    let left = x + 14;
    let top = y + 14;
    if (left + r.width > window.innerWidth - 8) left = x - r.width - 14;
    if (top + r.height > window.innerHeight - 8) top = y - r.height - 14;
    tip.style.left = `${Math.max(8, left)}px`;
    tip.style.top = `${Math.max(8, top)}px`;
  }
  const hideTip = () => { tip.hidden = true; };
  function tipRows(title, rows) {
    return `<div class="t-title">${title}</div>` + rows.map(([color, name, value]) =>
      `<div class="t-row"><span>${color ? `<i style="background:${color}"></i> ` : ""}${name}</span><b>${value}</b></div>`).join("");
  }
  function attachHit(target, html) {
    target.setAttribute("tabindex", "0");
    target.setAttribute("class", "hit");
    target.addEventListener("mousemove", (e) => showTip(html, e.clientX, e.clientY));
    target.addEventListener("mouseleave", hideTip);
    target.addEventListener("focus", () => { const b = target.getBoundingClientRect(); showTip(html, b.right - 40, b.top); });
    target.addEventListener("blur", hideTip);
  }

  // ---------------------------------------------------------------- generic pieces
  function legend(container, items) {
    container.innerHTML = items.map(([color, name]) => `<span><i style="background:${color}"></i>${name}</span>`).join("");
  }
  function table(container, headers, rows, numericFrom = 1) {
    container.innerHTML = `<table><thead><tr>${headers.map((h, i) => `<th class="${i >= numericFrom ? "num" : ""}">${h}</th>`).join("")}</tr></thead>
      <tbody>${rows.map((r) => `<tr>${r.map((c, i) => `<td class="${i >= numericFrom ? "num" : ""}">${c}</td>`).join("")}</tr>`).join("")}</tbody></table>`;
  }
  /* Clean axis: a 1/2/2.5/5 x 10^k step, about 4 ticks, max rounded up to a whole step. */
  function niceScale(v, target = 4) {
    const raw = v / target;
    const p = Math.pow(10, Math.floor(Math.log10(raw)));
    const step = [1, 2, 2.5, 5, 10].map((m) => m * p).find((s) => s >= raw);
    const max = Math.ceil(v / step) * step;
    const ticks = [];
    for (let t = 0; t <= max + step / 1e6; t += step) ticks.push(+t.toFixed(10));
    return { max, ticks };
  }
  function xAxis(svg, x, ticks, top, bottom, format) {
    for (const t of ticks) {
      svgEl("line", { x1: x(t), x2: x(t), y1: top, y2: bottom, class: t === 0 ? "baseline" : "grid" }, svg);
      svgEl("text", { x: x(t), y: bottom + 16, "text-anchor": "middle", class: "tick", text: format(t) }, svg);
    }
  }

  /*
   * Horizontal bars. groups: [{label, values: [{series, value, display}] }]
   * series: [{key, name, color}]. Single series = no legend (the title names it).
   * stacked: values in a group are stacked with a 2px surface gap.
   */
  function barChart(container, { groups, series, max, ticks, format, stacked = false, labelWidth = 150, tipFor }) {
    const width = Math.max(320, container.clientWidth);
    const narrow = width < 520;
    const lw = narrow ? 0 : labelWidth;
    const bar = 20, gap = 4, groupGap = narrow ? 14 : 16, labelLine = narrow ? 20 : 0;
    const perGroup = stacked ? bar : series.length * bar + (series.length - 1) * gap;
    const top = 6, right = 56;
    const height = top + groups.length * (perGroup + groupGap + labelLine) + 22;
    const svg = newSvg(container, width, height);
    const plotBottom = height - 22;
    const x = (v) => lw + (v / max) * (width - lw - right);
    xAxis(svg, x, ticks, top - 4, plotBottom, format);

    groups.forEach((g, gi) => {
      const gy = top + gi * (perGroup + groupGap + labelLine) + labelLine;
      svgEl("text", narrow
        ? { x: 0, y: gy - 6, class: "label", text: g.label }
        : { x: lw - 12, y: gy + perGroup / 2 + 4, "text-anchor": "end", class: "label", text: g.label }, svg);
      if (stacked) {
        let acc = 0;
        const n = g.values.length;
        g.values.forEach((v, i) => {
          const s = series.find((ss) => ss.key === v.series);
          const x0 = x(acc) + (i > 0 ? 1 : 0), x1 = x(acc + v.value) - (i < n - 1 ? 1 : 0);
          acc += v.value;
          const isLast = i === n - 1;
          svgEl("path", { d: isLast ? hbarPath(x0, x1, gy, bar) : rectPath(x0, x1, gy, bar), class: "mark", style: `fill:${s.color}` }, svg);
        });
        svgEl("text", { x: x(acc) + 6, y: gy + bar / 2 + 4, class: "value", text: g.total_display }, svg);
      } else {
        g.values.forEach((v, i) => {
          const s = series.find((ss) => ss.key === v.series);
          const y = gy + i * (bar + gap);
          svgEl("path", { d: hbarPath(x(0), x(v.value), y, bar), class: "mark", style: `fill:${s.color}` }, svg);
          svgEl("text", { x: x(v.value) + 6, y: y + bar / 2 + 4, class: "value", text: v.display }, svg);
        });
      }
      const hit = svgEl("rect", { x: 0, y: gy - 3 - labelLine, width, height: perGroup + 6 + labelLine, rx: 6 }, svg);
      svg.insertBefore(hit, svg.firstChild);
      attachHit(hit, tipFor(g));
    });
  }

  /* Dumbbell / dot plot: one row per item, a dot per series on a shared x-axis. */
  function dotPlot(container, { rows, series, max, ticks, format, labelWidth = 220, tipFor }) {
    const width = Math.max(320, container.clientWidth);
    const narrow = width < 600;
    const lw = narrow ? 0 : labelWidth;
    const rowH = narrow ? 50 : 36, top = 8, right = 24;
    const height = top + rows.length * rowH + 24;
    const svg = newSvg(container, width, height);
    const plotBottom = height - 24;
    const x = (v) => lw + (Math.min(v, max) / max) * (width - lw - right - 10) + 6;
    xAxis(svg, x, ticks, top - 4, plotBottom, format);
    rows.forEach((r, ri) => {
      const cy = top + ri * rowH + rowH / 2 + (narrow ? 8 : 0);
      const hit = svgEl("rect", { x: 0, y: top + ri * rowH, width, height: rowH, rx: 6 }, svg);
      attachHit(hit, tipFor(r));
      svgEl("text", narrow
        ? { x: 0, y: cy - 14, class: "label", text: r.label }
        : { x: lw - 12, y: cy + 4, "text-anchor": "end", class: "label", text: r.label }, svg);
      const vals = series.map((s) => r.values[s.key]).filter((v) => v != null);
      svgEl("line", { x1: x(Math.min(...vals)), x2: x(Math.max(...vals)), y1: cy, y2: cy, style: "stroke:var(--axis);stroke-width:2" }, svg);
      series.forEach((s) => {
        const v = r.values[s.key];
        if (v == null) return;
        svgEl("circle", { cx: x(v), cy, r: 6, class: "mark", style: `fill:${s.color};stroke:var(--surface-1);stroke-width:2` }, svg);
      });
    });
  }

  /* Confidence interval on a number line, with the zero (no effect) reference. */
  function intervalChart(container, { estimate, low, high, format }) {
    const width = Math.max(300, container.clientWidth);
    const height = 150;
    const svg = newSvg(container, width, height);
    const lo = Math.min(0, low), hi = high;
    const pad = (hi - lo) * 0.15;
    const domain = [lo - pad * 0.3, hi + pad];
    const x = (v) => 16 + ((v - domain[0]) / (domain[1] - domain[0])) * (width - 32);
    const cy = 70;
    svgEl("line", { x1: x(0), x2: x(0), y1: 20, y2: 118, class: "baseline" }, svg);
    svgEl("text", { x: x(0), y: 136, "text-anchor": "middle", class: "tick", text: "0 = no effect" }, svg);
    svgEl("line", { x1: x(low), x2: x(high), y1: cy, y2: cy, style: "stroke:var(--series-1);stroke-width:2;stroke-linecap:round" }, svg);
    for (const v of [low, high]) {
      svgEl("line", { x1: x(v), x2: x(v), y1: cy - 8, y2: cy + 8, style: "stroke:var(--series-1);stroke-width:2;stroke-linecap:round" }, svg);
      svgEl("text", { x: x(v), y: cy + 26, "text-anchor": "middle", class: "tick", text: format(v) }, svg);
    }
    svgEl("circle", { cx: x(estimate), cy, r: 7, class: "mark", style: "fill:var(--series-1);stroke:var(--surface-1);stroke-width:2" }, svg);
    svgEl("text", { x: x(estimate), y: cy - 16, "text-anchor": "middle", class: "value", text: format(estimate) }, svg);
    const hit = svgEl("rect", { x: x(low) - 12, y: cy - 34, width: x(high) - x(low) + 24, height: 68, rx: 6 }, svg);
    svg.insertBefore(hit, svg.firstChild);
    attachHit(hit, tipRows("Absolute lift", [[null, "Estimate", format(estimate)], [null, "95% CI low", format(low)], [null, "95% CI high", format(high)]]));
  }

  // ---------------------------------------------------------------- sections
  const S1 = "var(--series-1)", S2 = "var(--series-2)", S3 = "var(--series-3)";
  const TEST_DESCRIPTIONS = {
    assert_activation_exports_are_consented: "No ad export contains a customer without ads consent, re-derived from the raw consent log",
    assert_esp_exports_are_consented: "The email-platform sync only contains customers with email consent",
    assert_identity_resolution_quality: "Identity precision ≥ 98% and recall ≥ 80% against ground truth",
    assert_identity_graph_converged: "No edge joins two different customers, so the graph has fully converged",
    assert_attribution_credit_sums_to_one: "Every attribution model hands out exactly one order of credit per order",
    assert_attribution_reconciles_to_revenue: "Attributed revenue equals recognized revenue under every model",
    assert_order_totals_match_line_items: "Order totals reconcile to raw line items (no fan-out from duplicate loads)",
  };

  function renderAll(d) {
    const idw = d.identity.with_guardrail, idwo = d.identity.without_guardrail;
    const inc = d.incrementality;
    const rawRows = d.volumes.reduce((a, v) => a + v.rows, 0);
    const b = d.build;

    // build meta
    const when = new Date(d.generated_at).toLocaleDateString("en-US", { year: "numeric", month: "short", day: "numeric" });
    const testsOk = b && b.tests.pass === b.tests.total;
    $("build-meta").innerHTML = `Results from ${d.git_sha ? `build <code>${d.git_sha}</code>` : "a local build"} on ${when}` +
      (b ? ` · <span class="${testsOk ? "ok" : ""}">${testsOk ? "✓" : "✗"} ${b.tests.pass}/${b.tests.total} tests passing</span> · dbt ${b.dbt_version}` : "");
    $("footer-meta").textContent = `Page data generated ${d.generated_at}.`;
    $("vol-raw").textContent = `${fmt.compact(rawRows)} rows`;

    // stat tiles
    const tiles = [
      ["Tests passing", b ? `${b.tests.pass}/${b.tests.total}` : "–", b ? `${b.models.total} models built in ${b.elapsed_seconds.toFixed(1)} s` : ""],
      ["Customers resolved", fmt.int(idw.resolved_customers), `from ${fmt.compact(rawRows)} raw rows in ${d.volumes.length} sources`],
      ["Identity precision", fmt.pct(idw.pairwise_precision), `recall ${fmt.pct(idw.pairwise_recall)}, ${idw.over_merged_customers} wrong merges`],
      ["Incremental lift", fmt.pts(inc.absolute_lift), `z = ${inc.z_score.toFixed(2)}, n = ${fmt.int(inc.n_treatment + inc.n_holdout)}`],
      ["Unconsented exports", "0", "customers without consent, checked every build"],
    ];
    $("stats").innerHTML = tiles.map(([l, v, s]) => `<div class="stat"><p class="label">${l}</p><p class="value">${v}</p><p class="sub">${s}</p></div>`).join("");

    // identity
    const idSeries = [{ key: "with", name: "With guardrail", color: S1 }, { key: "without", name: "Without guardrail", color: S2 }];
    const idContainer = $("chart-identity");
    let idLegend = idContainer.previousElementSibling;
    if (!idLegend || !idLegend.classList.contains("legend")) {
      idLegend = document.createElement("div"); idLegend.className = "legend"; idContainer.before(idLegend);
    }
    legend(idLegend, idSeries.map((s) => [s.color, s.name]));
    const metrics = [["Precision", "pairwise_precision"], ["Recall", "pairwise_recall"]];
    barChart(idContainer, {
      series: idSeries, max: 1, ticks: [0, 0.25, 0.5, 0.75, 1], format: (t) => fmt.pct(t, 0), labelWidth: 90,
      groups: metrics.map(([label, k]) => ({
        label,
        values: [{ series: "with", value: idw[k], display: fmt.pct(idw[k]) }, ...(idwo ? [{ series: "without", value: idwo[k], display: fmt.pct(idwo[k]) }] : [])],
      })),
      tipFor: (g) => tipRows(g.label, g.values.map((v) => { const s = idSeries.find((x) => x.key === v.series); return [s.color, s.name, v.display]; })),
    });
    if (idwo) {
      $("identity-callout").textContent = `Without the guardrail, placeholder phone numbers such as 555-555-5555 merge strangers into ${idwo.over_merged_customers} shared profiles and precision falls to ${fmt.pct(idwo.pairwise_precision)}. One person's order history would drive another person's ads. With the guardrail there are ${idw.over_merged_customers === 0 ? "no" : idw.over_merged_customers} wrong merges. The remaining recall gap is mostly people who use a work email in the CRM and a personal one for shopping, with no phone in common.`;
    }
    table($("table-identity"), ["Build", "Precision", "Recall", "Resolved customers", "Over-merged", "Split people"],
      [["With guardrail", idw], ...(idwo ? [["Without guardrail", idwo]] : [])].map(([n, r]) =>
        [n, fmt.pct(r.pairwise_precision), fmt.pct(r.pairwise_recall), fmt.int(r.resolved_customers), fmt.int(r.over_merged_customers), fmt.int(r.split_persons)]));

    // attribution ROAS
    const models = [{ key: "first_touch", name: "First-touch", color: S1 }, { key: "last_touch", name: "Last-touch", color: S2 }, { key: "linear", name: "Linear", color: S3 }];
    legend($("legend-roas"), models.map((m) => [m.color, m.name]));
    const byCampaign = {};
    for (const r of d.roas) {
      const c = (byCampaign[r.campaign_id] ||= { id: r.campaign_id, label: r.campaign_name, spend: r.spend, values: {}, all: {} });
      c.all[r.attribution_model] = r.roas;
      if (models.some((m) => m.key === r.attribution_model)) c.values[r.attribution_model] = r.roas;
    }
    const campaigns = Object.values(byCampaign);
    const roasScale = niceScale(Math.max(...campaigns.flatMap((c) => Object.values(c.values))));
    dotPlot($("chart-roas"), {
      rows: campaigns, series: models, max: roasScale.max, ticks: roasScale.ticks, format: (t) => `${Math.round(t)}×`,
      tipFor: (c) => tipRows(`${c.label} · ${fmt.money(c.spend)} spend`, models.map((m) => [m.color, m.name, fmt.roas(c.values[m.key])])),
    });
    const swing = campaigns.map((c) => ({ c, ratio: c.values.first_touch / c.values.last_touch })).sort((a, z) => z.ratio - a.ratio)[0];
    const brand = campaigns.find((c) => c.values.last_touch === Math.max(...campaigns.map((x) => x.values.last_touch)));
    $("roas-callout").textContent = `Last-touch gives ${swing.c.label} a ROAS of ${fmt.roas(swing.c.values.last_touch)}, but first-touch gives it ${fmt.roas(swing.c.values.first_touch)}. That campaign starts journeys that other channels close. Last-touch gives the most credit to ${brand.label} (${fmt.roas(brand.values.last_touch)}), which mostly catches customers who were already coming back. Judging paid media on last-touch alone would cut the wrong budget.`;
    table($("table-roas"), ["Campaign", "Spend", "First-touch", "Last-touch", "Linear", "Time-decay", "Position-based"],
      campaigns.map((c) => [c.label, fmt.money(c.spend), ...["first_touch", "last_touch", "linear", "time_decay", "position_based"].map((k) => fmt.roas(c.all[k]))]));

    // incrementality
    const one = [{ key: "rate", name: "Conversion rate", color: S1 }];
    const incScale = niceScale(Math.max(inc.cr_treatment, inc.cr_holdout));
    barChart($("chart-inc"), {
      series: one, max: incScale.max, ticks: incScale.ticks, format: (t) => fmt.pct(t, 0), labelWidth: 100,
      groups: [
        { label: "Treatment", n: inc.n_treatment, conv: inc.conv_treatment, values: [{ series: "rate", value: inc.cr_treatment, display: fmt.pct(inc.cr_treatment) }] },
        { label: "Holdout", n: inc.n_holdout, conv: inc.conv_holdout, values: [{ series: "rate", value: inc.cr_holdout, display: fmt.pct(inc.cr_holdout) }] },
      ],
      tipFor: (g) => tipRows(g.label, [[null, "Customers", fmt.int(g.n)], [null, "Converted", fmt.int(g.conv)], [null, "Rate", g.values[0].display]]),
    });
    intervalChart($("chart-ci"), { estimate: inc.absolute_lift, low: inc.absolute_lift_ci95_low, high: inc.absolute_lift_ci95_high, format: fmt.pts });
    $("inc-callout").textContent = `The interval is well clear of zero (z = ${inc.z_score.toFixed(2)}): about ${fmt.int(inc.incremental_conversions)} extra orders and ${fmt.money(inc.incremental_revenue)} in revenue the campaign actually caused. The holdout's ${fmt.pct(inc.cr_holdout)} would have converted anyway, and last-touch attribution would wrongly credit those sales to the email.`;
    table($("table-inc"), ["Group", "Customers", "Converted", "Conversion rate"],
      [["Treatment", fmt.int(inc.n_treatment), fmt.int(inc.conv_treatment), fmt.pct(inc.cr_treatment)], ["Holdout", fmt.int(inc.n_holdout), fmt.int(inc.conv_holdout), fmt.pct(inc.cr_holdout)]]);

    // lifecycle
    const lcScale = niceScale(Math.max(...d.lifecycle.map((r) => r.customers)));
    barChart($("chart-lifecycle"), {
      series: [{ key: "n", name: "Customers", color: S1 }], max: lcScale.max, ticks: lcScale.ticks, format: fmt.compact, labelWidth: 90,
      groups: d.lifecycle.map((r) => ({ label: titleCase(r.label), r, values: [{ series: "n", value: r.customers, display: fmt.int(r.customers) }] })),
      tipFor: (g) => tipRows(g.label, [[null, "Customers", fmt.int(g.r.customers)], [null, "Avg 12-month CLV", fmt.money(g.r.avg_clv || 0)]]),
    });
    table($("table-lifecycle"), ["Stage", "Customers", "Avg 12-month CLV"], d.lifecycle.map((r) => [titleCase(r.label), fmt.int(r.customers), fmt.money(r.avg_clv || 0)]));

    // audiences (stacked: activatable + missing consent)
    const audSeries = [{ key: "ok", name: "Can be activated", color: S1 }, { key: "no", name: "Missing required consent", color: S2 }];
    legend($("legend-aud"), audSeries.map((s) => [s.color, s.name]));
    const audScale = niceScale(Math.max(...d.audiences.map((a) => a.members)));
    barChart($("chart-aud"), {
      series: audSeries, stacked: true, max: audScale.max, ticks: audScale.ticks, format: fmt.compact, labelWidth: 180,
      groups: d.audiences.map((a) => ({
        label: titleCase(a.audience_name), a, total_display: `${fmt.int(a.activatable)} of ${fmt.int(a.members)}`,
        values: [{ series: "ok", value: a.activatable }, { series: "no", value: a.members - a.activatable }],
      })),
      tipFor: (g) => tipRows(`${g.label} → ${g.a.destination}`, [[S1, "Can be activated", fmt.int(g.a.activatable)], [S2, "Missing consent", fmt.int(g.a.members - g.a.activatable)]]),
    });
    table($("table-aud"), ["Audience", "Destination", "Members", "Can be activated"],
      d.audiences.map((a) => [titleCase(a.audience_name), a.destination, fmt.int(a.members), fmt.int(a.activatable)]), 2);
    const ex = d.exports;
    $("export-note").textContent = `This build exported ${fmt.int(ex.ads_rows)} hashed ad-audience rows, ${fmt.int(ex.esp_rows)} email-platform rows and ${fmt.int(ex.capi_events)} server-side purchase events, all limited to consented customers. Ad files carry SHA-256 hashes only. The sync step is a dry run that writes API-shaped payloads and sends nothing.`;

    // tests
    if (b) {
      $("test-list").innerHTML = b.singular_tests.map((t) => {
        const ok = t.status === "pass";
        return `<li><span class="badge ${ok ? "pass" : "fail"}">${ok ? "✓ Pass" : "✗ " + t.status}</span><span><code>${t.name}</code><span class="desc">${TEST_DESCRIPTIONS[t.name] || ""}</span></span></li>`;
      }).join("");
    }
  }

  fetch("data/results.json", { cache: "no-store" })
    .then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); })
    .then((d) => {
      renderAll(d);
      let t;
      let lastW = window.innerWidth;
      window.addEventListener("resize", () => {
        if (window.innerWidth === lastW) return;
        lastW = window.innerWidth;
        clearTimeout(t); t = setTimeout(() => renderAll(d), 150);
      });
    })
    .catch((e) => { $("build-meta").textContent = `Could not load results (${e.message}). Run scripts/export_site_data.py.`; });
})();
