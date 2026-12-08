#!/usr/bin/env python3
"""Generate a deterministic, synthetic multi-source marketing dataset.

The output imitates the raw landing zone of an office-supplies retailer:
ecommerce accounts and orders, CRM contacts, ESP (email) events, web/app
clickstream, paid-media spend, CDP consent records, lead captures, and a
holdout experiment.

The data is deliberately messy so the dbt project has real work to do:
  * the same person shows up under different emails, phone formats, devices
  * emails arrive in mixed case with stray whitespace
  * CRM has duplicate contacts and junk placeholder phone numbers
  * some order rows are loaded twice
  * consent is granted, denied and revoked over time

A ground-truth identity file (_truth_identity.csv) is also written so the
identity-resolution step can be scored for precision and recall. Nothing in
the pipeline itself reads it except the evaluation model.

Usage:
    python scripts/generate_data.py --people 4000 --as-of 2026-12-08
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import math
import random
import re
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from faker import Faker

HISTORY_DAYS = 730          # clickstream / orders / spend history
ESP_RETENTION_DAYS = 365    # the ESP only keeps 12 months of events
WINBACK_DAYS_BEFORE_END = 45

CATEGORIES = {
    # name: (slug, min_price, max_price, max_qty)
    "Paper": ("paper", 6, 55, 10),
    "Ink & Toner": ("ink-toner", 22, 160, 4),
    "Furniture": ("furniture", 70, 650, 2),
    "Technology": ("technology", 15, 950, 2),
    "Breakroom": ("breakroom", 4, 65, 6),
    "Cleaning": ("cleaning", 5, 55, 6),
    "School Supplies": ("school-supplies", 2, 30, 8),
}

# Traffic sources. Paid campaigns carry spend; organic sources do not.
SOURCES = {
    "direct":   dict(kind="organic", utm=None, referrer=None, cvr=0.080),
    "organic":  dict(kind="organic", utm=None, referrer="https://www.google.com/", cvr=0.050),
    "referral": dict(kind="organic", utm=None, referrer="https://www.reddit.com/", cvr=0.030),
    "C001": dict(kind="paid", cvr=0.100, cpc=1.20, ctr=0.060,
                 name="Search - Brand", channel="paid_search", platform="google_ads",
                 objective="retention", utm=("google", "cpc", "c001_search_brand")),
    "C002": dict(kind="paid", cvr=0.050, cpc=3.40, ctr=0.035,
                 name="Search - Non-brand Ink & Toner", channel="paid_search", platform="google_ads",
                 objective="acquisition", utm=("google", "cpc", "c002_search_nonbrand_ink")),
    "C003": dict(kind="paid", cvr=0.015, cpc=2.10, ctr=0.012,
                 name="Social - Prospecting Lookalike", channel="paid_social", platform="meta_ads",
                 objective="acquisition", utm=("facebook", "paid_social", "c003_social_prospecting")),
    "C004": dict(kind="paid", cvr=0.060, cpc=1.50, ctr=0.018,
                 name="Social - Cart Retargeting", channel="paid_social", platform="meta_ads",
                 objective="retention", utm=("facebook", "paid_social", "c004_social_retargeting")),
    "C005": dict(kind="paid", cvr=0.010, cpc=1.80, ctr=0.002,
                 name="Display - Back to Business", channel="display", platform="trade_desk",
                 objective="acquisition", utm=("tradedesk", "display", "c005_display_b2b")),
    "C006": dict(kind="paid", cvr=0.070, cpc=2.40, ctr=0.020,
                 name="Affiliate - Coupon Partners", channel="affiliate", platform="impact",
                 objective="acquisition", utm=("impact", "affiliate", "c006_affiliate_coupons")),
    "E001": dict(kind="email", cvr=0.070, name="Email - Weekly Deals", channel="email", platform="esp",
                 objective="retention", utm=("newsletter", "email", "e001_weekly_deals")),
    "E002": dict(kind="email", cvr=0.090, name="Email - Welcome Series", channel="email", platform="esp",
                 objective="onboarding", utm=("newsletter", "email", "e002_welcome_series")),
    "E003": dict(kind="email", cvr=0.300, name="Email - Win-back Holdout Test", channel="email",
                 platform="esp", objective="retention", utm=("newsletter", "email", "e003_winback_test")),
}
NATURAL_SOURCE_WEIGHTS = [
    ("direct", 0.27), ("organic", 0.22), ("referral", 0.04), ("C001", 0.11), ("C002", 0.08),
    ("C003", 0.10), ("C004", 0.06), ("C005", 0.06), ("C006", 0.06),
]
JUNK_PHONES = ["000-000-0000", "555-555-5555", "(999) 999-9999", "123-456-7890"]
DEVICE_TYPES = [("web_desktop", 0.5), ("web_mobile", 0.3), ("ios_app", 0.12), ("android_app", 0.08)]
LEAD_SOURCES = [("meta_lead_ads", 0.35), ("newsletter_popup", 0.40), ("sweepstakes", 0.15), ("b2b_trade_show", 0.10)]


def weighted(rng: random.Random, pairs):
    r, acc = rng.random(), 0.0
    for value, w in pairs:
        acc += w
        if r < acc:
            return value
    return pairs[-1][0]


def poisson(rng: random.Random, lam: float) -> int:
    if lam <= 0:
        return 0
    if lam > 40:
        return max(0, int(round(rng.gauss(lam, math.sqrt(lam)))))
    limit, k, p = math.exp(-lam), 0, 1.0
    while True:
        p *= rng.random()
        if p <= limit:
            return k
        k += 1


def ts(t: dt.datetime) -> str:
    return t.strftime("%Y-%m-%d %H:%M:%S")


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", text.lower())


@dataclass
class Person:
    pid: int
    first: str
    last: str
    personal_email: str
    work_email: str | None
    phone: str
    devices: list
    has_account: bool
    is_business: bool
    company: str | None
    kind: str                     # established | new | prospect
    start: dt.datetime
    propensity: float
    activity: float
    email_eng: float
    email_consent: bool
    ads_consent: bool
    cat_weights: list
    zip_code: str
    lead: tuple | None = None
    unsub_at: dt.datetime | None = None
    planned: list = field(default_factory=list)   # (ts, source, cvr_override)
    orders: list = field(default_factory=list)    # order timestamps
    crm_ids: list = field(default_factory=list)

    @property
    def account_id(self) -> str:
        return f"A{100000 + self.pid}"


class Generator:
    def __init__(self, n_people: int, as_of: dt.date, seed: int, out: Path):
        self.rng = random.Random(seed)
        Faker.seed(seed)
        self.fake = Faker("en_US")
        self.n_people = n_people
        self.end = dt.datetime.combine(as_of, dt.time(0))
        self.start = self.end - dt.timedelta(days=HISTORY_DAYS)
        self.esp_start = self.end - dt.timedelta(days=ESP_RETENTION_DAYS)
        self.out = out
        self.tables: dict[str, list] = defaultdict(list)
        self.paid_clicks: dict[tuple, int] = defaultdict(int)
        self.ids = defaultdict(int)
        self.skus = {
            cat: [(f"{s[:3].upper()}-{i:04d}", round(self.rng.uniform(lo, hi), 2)) for i in range(30)]
            for cat, (s, lo, hi, _) in CATEGORIES.items()
        }
        self.people: list[Person] = []

    # ------------------------------------------------------------------ helpers
    def next_id(self, prefix: str, width: int = 8) -> str:
        self.ids[prefix] += 1
        return f"{prefix}{self.ids[prefix]:0{width}d}"

    def noisy_email(self, email: str) -> str:
        return self.rng.choice([email, email, email, email.upper(), email.title(), f" {email}", f"{email} "])

    def fmt_phone(self, digits: str) -> str:
        a, b, c = digits[:3], digits[3:6], digits[6:]
        return self.rng.choice([f"({a}) {b}-{c}", f"{a}-{b}-{c}", f"{a}.{b}.{c}", f"+1 {a} {b} {c}", f"1{digits}", digits])

    def loaded(self, t: dt.datetime) -> str:
        return ts(min(t + dt.timedelta(minutes=self.rng.randint(5, 240)), self.end + dt.timedelta(hours=6)))

    def rand_time(self, lo: dt.datetime, hi: dt.datetime) -> dt.datetime:
        span = max((hi - lo).total_seconds(), 1)
        t = lo + dt.timedelta(seconds=self.rng.random() * span)
        # pull towards daytime hours
        hour = int(weighted(self.rng, [(h, w) for h, w in zip(range(24), _HOUR_WEIGHTS)]))
        t = t.replace(hour=hour, minute=self.rng.randint(0, 59), second=self.rng.randint(0, 59))
        return min(max(t, lo), hi - dt.timedelta(seconds=1))

    # ------------------------------------------------------------------ people
    def make_people(self):
        rng, fake = self.rng, self.fake
        used_emails = set()
        for pid in range(self.n_people):
            first, last = fake.first_name(), fake.last_name()
            domain = weighted(rng, [("gmail.com", .45), ("yahoo.com", .15), ("outlook.com", .15),
                                    ("icloud.com", .1), ("aol.com", .05), ("comcast.net", .1)])
            base = f"{first}{rng.choice(['.', '', '_'])}{last}".lower()
            email = f"{base}@{domain}"
            while email in used_emails:
                email = f"{base}{rng.randint(1, 999)}@{domain}"
            used_emails.add(email)

            is_business = rng.random() < 0.30
            company = fake.company() if is_business else None
            work_email = None
            if (is_business and rng.random() < 0.7) or rng.random() < 0.08:
                company = company or fake.company()
                work_email = f"{first[0]}{last}@{slug(company)[:20]}.com".lower()
                if work_email in used_emails:
                    work_email = f"{first}.{last}{pid}@{slug(company)[:20]}.com".lower()
                used_emails.add(work_email)

            kind = weighted(rng, [("established", .40), ("new", .45), ("prospect", .15)])
            if kind == "established":
                start = self.start + dt.timedelta(days=rng.randint(0, 60))
            else:
                start = self.rand_time(self.start, self.end - dt.timedelta(days=3))

            n_devices = weighted(rng, [(1, .5), (2, .35), (3, .15)])
            devices = [("%032x" % rng.getrandbits(128), weighted(rng, DEVICE_TYPES)) for _ in range(n_devices)]
            prefs = [rng.random() ** 3 for _ in CATEGORIES]
            if is_business:  # businesses buy more paper, ink and breakroom
                prefs = [w * m for w, m in zip(prefs, [2.5, 3, 1.2, 1.3, 2, 1.5, 0.3])]
            total = sum(prefs)
            p = Person(
                pid=pid, first=first, last=last, personal_email=email, work_email=work_email,
                phone=f"{rng.randint(201, 989)}{rng.randint(200, 999)}{rng.randint(0, 9999):04d}",
                devices=devices, has_account=kind != "prospect" and rng.random() < 0.72,
                is_business=is_business, company=company, kind=kind, start=start,
                propensity=0.08 if kind == "prospect" else rng.lognormvariate(0, 0.6),
                activity=rng.lognormvariate(0, 0.7) * (1.4 if is_business else 1.0),
                email_eng=rng.lognormvariate(0, 0.6),
                email_consent=rng.random() < 0.68, ads_consent=rng.random() < 0.60,
                cat_weights=[(c, w / total) for c, w in zip(CATEGORIES, prefs)],
                zip_code=fake.zipcode(),
            )
            if kind == "prospect" or (kind == "new" and rng.random() < 0.5):
                source = weighted(rng, LEAD_SOURCES)
                captured = max(self.start, start - dt.timedelta(days=rng.randint(0, 20), hours=rng.randint(0, 23)))
                lead_email = work_email if (source == "b2b_trade_show" and work_email) else email
                p.lead = (source, captured, lead_email)
                p.email_consent = p.email_consent or rng.random() < 0.8  # leads usually opt in
            self.people.append(p)

    def write_leads_and_consent(self):
        rng = self.rng
        for p in self.people:
            if p.lead:
                source, captured, lead_email = p.lead
                self.tables["lead_captures"].append(dict(
                    lead_id=self.next_id("L"), email=self.noisy_email(lead_email), lead_source=source,
                    zip_code=p.zip_code, captured_at=ts(captured), _loaded_at=self.loaded(captured)))
            granted_at = p.lead[1] if p.lead else p.start
            for purpose, granted in (("email_marketing", p.email_consent), ("ads_personalization", p.ads_consent)):
                src = "lead_form" if p.lead else rng.choice(["web_signup", "checkout", "account_settings"])
                if granted:
                    self.add_consent(p.personal_email, purpose, "granted", src, granted_at)
                    if purpose == "ads_personalization" and rng.random() < 0.08:
                        self.add_consent(p.personal_email, purpose, "revoked", "privacy_center",
                                         self.rand_time(granted_at, self.end))
                elif rng.random() < 0.35:
                    self.add_consent(p.personal_email, purpose, "denied", src, granted_at)

    def add_consent(self, email, purpose, status, source, at):
        self.tables["consent_events"].append(dict(
            consent_event_id=self.next_id("CN"), email=self.noisy_email(email), purpose=purpose,
            status=status, source=source, updated_at=ts(at), _loaded_at=self.loaded(at)))

    # ------------------------------------------------------------------ email
    def send_email(self, p: Person, campaign: str, at: dt.datetime, open_p: float, click_p: float):
        """Write send/open/click/unsubscribe events. Returns click time or None."""
        rng, mid = self.rng, self.next_id("M", 9)
        row = lambda kind, t: self.tables["email_events"].append(dict(
            email_event_id=self.next_id("EV", 9), message_id=mid, campaign_id=campaign,
            email=p.personal_email, event_type=kind, event_ts=ts(t), _loaded_at=self.loaded(t)))
        row("send", at)
        click_at = None
        if rng.random() < min(open_p * p.email_eng, 0.9):
            open_at = at + dt.timedelta(minutes=rng.randint(2, 2000))
            if open_at < self.end:
                row("open", open_at)
                if rng.random() < min(click_p * p.email_eng, 0.8):
                    click_at = open_at + dt.timedelta(seconds=rng.randint(5, 300))
                    if click_at < self.end:
                        row("click", click_at)
                    else:
                        click_at = None
                if rng.random() < 0.004:
                    unsub = open_at + dt.timedelta(minutes=1)
                    if unsub < self.end:
                        row("unsubscribe", unsub)
                        p.unsub_at = unsub
                        self.add_consent(p.personal_email, "email_marketing", "revoked", "esp_unsubscribe", unsub)
        return click_at

    def subscribed(self, p: Person, at: dt.datetime) -> bool:
        joined = p.lead[1] if p.lead else p.start
        return p.email_consent and joined <= at and (p.unsub_at is None or p.unsub_at > at)

    def weekly_deals(self):
        day = self.esp_start + dt.timedelta(days=(1 - self.esp_start.weekday()) % 7)  # first Tuesday
        while day < self.end:
            send_at = day.replace(hour=10)
            for p in self.people:
                if self.subscribed(p, send_at):
                    click = self.send_email(p, "E001", send_at, 0.20, 0.16)
                    if click:
                        p.planned.append((click, "E001", None))
            day += dt.timedelta(days=7)

    # ------------------------------------------------------------------ sessions
    def plan_natural_sessions(self):
        for p in self.people:
            years = (self.end - p.start).days / 365
            for _ in range(poisson(self.rng, 8 * p.activity * years)):
                p.planned.append((self.rand_time(p.start, self.end), None, None))

    def run_planned(self, p: Person):
        for at, source, cvr in sorted(p.planned, key=lambda x: x[0]):
            self.session(p, at, source, cvr)
        p.planned = []

    def session(self, p: Person, at: dt.datetime, source: str | None, cvr_override: float | None):
        rng = self.rng
        anon, dev_type = rng.choice(p.devices)
        if source is None:
            source = weighted(rng, NATURAL_SOURCE_WEIGHTS)
            if source == "C004" and not p.orders:
                source = "C003"          # can't retarget someone who never visited the cart
            elif source == "C003" and p.orders and rng.random() < 0.6:
                source = "C004"
        meta = SOURCES[source]
        cvr = cvr_override if cvr_override is not None else meta["cvr"] * p.propensity
        converts = rng.random() < min(cvr, 0.6)
        if meta["kind"] == "paid":
            self.paid_clicks[(at.date(), source)] += 1

        t = at
        def event(kind, page, **extra):
            nonlocal t
            if t >= self.end:
                return
            utm = meta["utm"] if kind == "landing" else None
            self.tables["web_events"].append(dict(
                event_id=self.next_id("W", 10), anonymous_id=anon, event_ts=ts(t),
                event_type="page_view" if kind == "landing" else kind, page_path=page,
                utm_source=utm[0] if utm else None, utm_medium=utm[1] if utm else None,
                utm_campaign=utm[2] if utm else None,
                referrer=meta.get("referrer") if kind == "landing" else None,
                device_type=dev_type, user_email=extra.get("user_email"), order_id=extra.get("order_id"),
                _loaded_at=self.loaded(t)))
            t += dt.timedelta(seconds=rng.randint(15, 240))

        cats = [weighted(rng, p.cat_weights) for _ in range(rng.randint(1, 3))]
        event("landing", "/" if meta["kind"] != "paid" else f"/c/{CATEGORIES[cats[0]][0]}")
        for _ in range(rng.randint(0, 3)):
            event("page_view", rng.choice(["/deals", "/search", "/c/" + CATEGORIES[rng.choice(cats)][0]]))
        for c in cats:
            sku = rng.choice(self.skus[c])[0]
            event("product_view", f"/p/{CATEGORIES[c][0]}/{sku}")
        logged_in = p.has_account and (rng.random() < (0.85 if converts else 0.30))
        if logged_in:
            event("identify", "/account/login", user_email=self.noisy_email(p.personal_email))
        if converts or rng.random() < 0.22:
            event("add_to_cart", "/cart")
        if converts and t < self.end:
            order_id = self.order(p, t, dev_type, logged_in, cats)
            if not logged_in and rng.random() < 0.5:
                event("identify", "/checkout", user_email=self.noisy_email(p.personal_email))
            event("checkout_completed", "/checkout/confirmation", order_id=order_id)

    def order(self, p: Person, at: dt.datetime, dev_type: str, logged_in: bool, cats: list) -> str:
        rng = self.rng
        order_id = self.next_id("O", 8)
        promo = rng.choice([None, None, None, "SAVE10", "INK20", "WELCOME15"])
        for line in range(1, weighted(rng, [(1, .35), (2, .3), (3, .2), (4, .1), (5, .05)]) + 1):
            cat = cats[line - 1] if line <= len(cats) else weighted(rng, p.cat_weights)
            sku, price = rng.choice(self.skus[cat])
            qty = rng.randint(1, CATEGORIES[cat][3] if p.is_business else max(1, CATEGORIES[cat][3] // 2))
            disc = round(price * qty * {None: 0, "SAVE10": .10, "INK20": .20 if cat == "Ink & Toner" else 0,
                                         "WELCOME15": .15 if not p.orders else 0}[promo], 2)
            self.tables["order_items"].append(dict(
                order_id=order_id, line_number=line, sku=sku, category=cat, quantity=qty,
                unit_price=price, discount_amount=disc, _loaded_at=self.loaded(at)))
        row = dict(
            order_id=order_id, account_id=p.account_id if logged_in else None,
            guest_email=None if logged_in else self.noisy_email(p.personal_email),
            order_ts=ts(at), platform="app" if "app" in dev_type else "web",
            order_status=weighted(rng, [("completed", .95), ("returned", .03), ("cancelled", .02)]),
            promo_code=promo, currency="USD", _loaded_at=self.loaded(at))
        self.tables["orders"].append(row)
        if rng.random() < 0.005:  # duplicate load from a retried extract
            self.tables["orders"].append({**row, "_loaded_at": ts(dt.datetime.fromisoformat(row["_loaded_at"]) + dt.timedelta(hours=1))})
        p.orders.append(at)
        return order_id

    # ------------------------------------------------------------------ lifecycle email programs
    def welcome_series(self):
        for p in self.people:
            if not p.orders:
                continue
            first = min(p.orders)
            if first < self.esp_start:
                continue
            for delay in (1, 4, 8):
                at = (first + dt.timedelta(days=delay)).replace(hour=9, minute=0, second=0)
                if at < self.end and self.subscribed(p, at):
                    click = self.send_email(p, "E002", at, 0.45, 0.22)
                    if click:
                        p.planned.append((click, "E002", None))
            self.run_planned(p)

    def winback_experiment(self):
        rng = self.rng
        test_at = (self.end - dt.timedelta(days=WINBACK_DAYS_BEFORE_END)).replace(hour=11)
        for p in self.people:
            prior = [o for o in p.orders if o < test_at]
            if not prior or max(prior) > test_at - dt.timedelta(days=90) or not self.subscribed(p, test_at):
                continue
            variant = "treatment" if rng.random() < 0.8 else "holdout"
            self.tables["experiment_assignments"].append(dict(
                experiment_id="EXP_WINBACK_Q4", campaign_id="E003", email=self.noisy_email(p.personal_email),
                variant=variant, assigned_at=ts(test_at), _loaded_at=self.loaded(test_at)))
            if variant == "treatment":
                for delay in (0, 7):
                    click = self.send_email(p, "E003", test_at + dt.timedelta(days=delay), 0.35, 0.40)
                    if click:
                        p.planned.append((click, "E003", 0.30))
                self.run_planned(p)

    # ------------------------------------------------------------------ dimension-like extracts
    def campaigns_and_spend(self):
        for cid, m in SOURCES.items():
            if m["kind"] == "organic":
                continue
            self.tables["campaigns"].append(dict(
                campaign_id=cid, campaign_name=m["name"], channel=m["channel"], platform=m["platform"],
                objective=m["objective"], utm_campaign=m["utm"][2],
                start_date=(self.start if cid != "E003" else self.end - dt.timedelta(days=WINBACK_DAYS_BEFORE_END)).date().isoformat(),
                end_date=None))
        for (day, cid), sessions in sorted(self.paid_clicks.items()):
            m = SOURCES[cid]
            clicks = max(sessions, round(sessions / 0.88))
            impressions = round(clicks / m["ctr"] * self.rng.uniform(0.85, 1.15))
            at = dt.datetime.combine(day, dt.time(23, 59))
            self.tables["ad_spend_daily"].append(dict(
                spend_date=day.isoformat(), platform=m["platform"], campaign_id=cid, impressions=impressions,
                clicks=clicks, spend=round(clicks * m["cpc"] * self.rng.uniform(0.85, 1.15), 2), currency="USD",
                _loaded_at=self.loaded(at)))

    def accounts_and_crm(self):
        rng = self.rng
        for p in self.people:
            if p.has_account:
                self.tables["ecommerce_customers"].append(dict(
                    account_id=p.account_id, email=self.noisy_email(p.personal_email),
                    phone=self.fmt_phone(p.phone) if rng.random() < 0.6 else None,
                    first_name=p.first, last_name=p.last, zip_code=p.zip_code,
                    created_at=ts(p.start), _loaded_at=self.loaded(self.end - dt.timedelta(hours=8))))
            if (p.orders or p.is_business) and rng.random() < 0.6:
                n = len(p.orders)
                tier = "Premier" if n > 8 else "Plus" if n > 3 else "Member"
                email = p.work_email if (p.work_email and rng.random() < 0.8) else p.personal_email
                for dup in range(2 if rng.random() < 0.05 else 1):
                    crm_id = self.next_id("CRM", 7)
                    p.crm_ids.append(crm_id)
                    r = rng.random()
                    phone = rng.choice(JUNK_PHONES) if r < 0.04 else (self.fmt_phone(p.phone) if r < 0.9 else None)
                    updated = self.rand_time(p.start, self.end)
                    self.tables["crm_contacts"].append(dict(
                        crm_contact_id=crm_id, email=self.noisy_email(email), phone=phone,
                        first_name=p.first if not dup else p.first.upper(), last_name=p.last,
                        company_name=p.company if p.is_business else None,
                        account_type="business" if p.is_business else "consumer",
                        loyalty_tier=tier if not dup else rng.choice(["Member", tier]),
                        updated_at=ts(updated), _loaded_at=self.loaded(self.end - dt.timedelta(hours=7))))

    def truth(self):
        for p in self.people:
            rows = [("email", p.personal_email), ("phone", p.phone)]
            if p.work_email:
                rows.append(("email", p.work_email))
            if p.has_account:
                rows.append(("account_id", p.account_id))
            rows += [("crm_contact_id", c) for c in p.crm_ids]
            rows += [("anonymous_id", d[0]) for d in p.devices]
            for kind, value in rows:
                self.tables["_truth_identity"].append(dict(identifier_type=kind, identifier_value=value, person_id=p.pid))

    # ------------------------------------------------------------------ run
    def run(self):
        self.make_people()
        self.write_leads_and_consent()
        self.weekly_deals()
        self.plan_natural_sessions()
        for p in self.people:
            self.run_planned(p)
        self.welcome_series()
        self.winback_experiment()
        self.campaigns_and_spend()
        self.accounts_and_crm()
        self.truth()
        self.write()

    def write(self):
        self.out.mkdir(parents=True, exist_ok=True)
        for name, rows in sorted(self.tables.items()):
            path = self.out / f"{name}.csv"
            with path.open("w", newline="") as fh:
                writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
                writer.writeheader()
                writer.writerows(rows)
            print(f"  {name:<24} {len(rows):>9,} rows")


_HOUR_WEIGHTS = [0.005, 0.003, 0.002, 0.002, 0.003, 0.008, 0.02, 0.04, 0.06, 0.07, 0.072, 0.07,
                 0.068, 0.068, 0.066, 0.062, 0.058, 0.055, 0.052, 0.054, 0.056, 0.048, 0.03, 0.028]
_s = sum(_HOUR_WEIGHTS)
_HOUR_WEIGHTS = [w / _s for w in _HOUR_WEIGHTS]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--people", type=int, default=4000)
    ap.add_argument("--as-of", type=dt.date.fromisoformat, default=dt.date.today(),
                    help="last day of data (exclusive); defaults to today so source freshness passes")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--out", type=Path, default=Path(__file__).resolve().parent.parent / "data" / "raw")
    args = ap.parse_args()
    print(f"Generating {args.people:,} people, history ending {args.as_of} -> {args.out}")
    Generator(args.people, args.as_of, args.seed, args.out).run()


if __name__ == "__main__":
    main()
