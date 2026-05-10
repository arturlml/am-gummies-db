# Metrics Catalog — AM Gummies KPIs

**Owner:** Artur Leao de Menezes Lobao
**Updated:** 2026-05-09
**BI Layer:** All metrics are computed from Gold schema views in Power BI / Tableau.

---

## Revenue & Growth

### MRR — Monthly Recurring Revenue

| Field | Value |
|-------|-------|
| **Formula** | `SUM(net_revenue_brl) FILTER (WHERE is_subscription_order = TRUE AND status = 'paid') / months_in_period` |
| **Source View** | `gold.fact_orders` |
| **Dimension** | `gold.dim_date` (filter by month) |
| **Available From** | MVP (Phase 1) |
| **Notes** | Only subscription orders. Exclude refunded/cancelled orders. |

---

### ARR — Annual Recurring Revenue

| Field | Value |
|-------|-------|
| **Formula** | `MRR × 12` |
| **Source View** | Derived from `gold.fact_orders` |
| **Available From** | MVP (Phase 1) |
| **Notes** | Forward-looking projection based on current MRR. |

---

### LTV — Customer Lifetime Value

| Field | Value |
|-------|-------|
| **Formula** | `SUM(ltv_brl) / COUNT(DISTINCT customer_key)` (average LTV) or `ltv_brl` per customer |
| **Source View** | `gold.dim_customer` |
| **Available From** | MVP (Phase 1) |
| **Notes** | LTV is pre-computed per customer in dim_customer. Use segment filter for VIP vs regular comparison. |

---

### CAC — Customer Acquisition Cost

| Field | Value |
|-------|-------|
| **Formula** | `Total Marketing Spend (BRL) / New Customers Acquired in Period` |
| **Source View** | `gold.dim_customer` (new customers), marketing spend from external source (Meta Ads, Google Ads) |
| **Available From** | MVP (Phase 1) — requires manual marketing spend input |
| **Notes** | New customers = first_order_date within period. Marketing spend must be imported from ad platforms. |

---

## Retention & Churn

### Churn Rate (Monthly Subscription)

| Field | Value |
|-------|-------|
| **Formula** | `Cancelled subscriptions in month / Active subscriptions at start of month × 100` |
| **Source View** | `gold.dim_subscription` |
| **Available From** | MVP (Phase 1) |
| **Notes** | Filter `status = 'cancelled'` and group by cohort_month for cohort churn analysis. |

---

### Subscription Cohort Retention

| Field | Value |
|-------|-------|
| **Formula** | `Active subscriptions from cohort M in month M+N / Total subscriptions from cohort M × 100` |
| **Source View** | `gold.dim_subscription` |
| **Available From** | MVP (Phase 1) |
| **Notes** | Group by cohort_month and months_active. Standard retention curve. |

---

## Marketing & Funnel

### Funnel Conversion Rate

| Field | Value |
|-------|-------|
| **Formula** | `Sessions with 'purchase' event / Sessions with 'pageview' event × 100` |
| **Source View** | `gold.fact_funnel_events` |
| **Dimension** | `gold.dim_date`, `gold.dim_channel` |
| **Available From** | MVP (Phase 1) |
| **Notes** | Can be broken down by channel_group to compare paid vs organic conversion. Step funnel: pageview → add_cart → checkout_start → purchase. |

---

### Cart Recovery Rate

| Field | Value |
|-------|-------|
| **Formula** | `Recovered carts / Total abandoned carts × 100` |
| **Source View** | `silver.abandoned_carts` (direct query — not in Gold yet) |
| **Available From** | MVP (Phase 1) |
| **Notes** | Recovered = recovered_at IS NOT NULL. Can segment by recovery_email_sent_at to measure email recovery effectiveness. |

---

### Cart Abandonment Rate

| Field | Value |
|-------|-------|
| **Formula** | `Sessions with 'add_cart' but no 'purchase' / Sessions with 'add_cart' × 100` |
| **Source View** | `gold.fact_funnel_events` |
| **Available From** | MVP (Phase 1) |

---

## Email

### Email Open Rate

| Field | Value |
|-------|-------|
| **Formula** | `open_rate_pct` (pre-computed) |
| **Source View** | `gold.fact_email_performance` |
| **Available From** | FULL (Phase 4) |
| **Notes** | Available per sequence step. Compare across sequences with sequence_trigger filter. |

---

### Email Click-Through Rate (CTR)

| Field | Value |
|-------|-------|
| **Formula** | `ctr_pct` (pre-computed) |
| **Source View** | `gold.fact_email_performance` |
| **Available From** | FULL (Phase 4) |

---

### Email Revenue per Send

| Field | Value |
|-------|-------|
| **Formula** | `SUM(net_revenue_brl from orders attributed to email) / sent_count` |
| **Source View** | `gold.fact_orders` (channel_group = 'email') JOIN `gold.fact_email_performance` |
| **Available From** | FULL (Phase 4) |

---

## AI Performance

### AI Recommendation Acceptance Rate

| Field | Value |
|-------|-------|
| **Formula** | `COUNT(*) FILTER (WHERE accepted = TRUE) / COUNT(*) FILTER (WHERE accepted IS NOT NULL) × 100` |
| **Source View** | `gold.fact_ai_performance` |
| **Available From** | FULL (Phase 5) |
| **Notes** | Exclude rows where accepted IS NULL (not yet acted on). Use confidence_score buckets for model calibration analysis. |

---

### Revenue per AI Recommendation

| Field | Value |
|-------|-------|
| **Formula** | `SUM(revenue_attributed_brl) / COUNT(DISTINCT recommendation_id)` |
| **Source View** | `gold.fact_ai_performance` |
| **Available From** | FULL (Phase 5) |
| **Notes** | Measures direct revenue impact of AI recommendations. Compare by product_key to identify best-performing recommendation targets. |

---

### AI Recommendation Conversion Rate

| Field | Value |
|-------|-------|
| **Formula** | `COUNT(*) FILTER (WHERE converted = TRUE) / COUNT(*) × 100` |
| **Source View** | `gold.fact_ai_performance` |
| **Available From** | FULL (Phase 5) |

---

## Customer Experience

### NPS Proxy (Rating Distribution)

| Field | Value |
|-------|-------|
| **Formula** | `% rating 4-5 (Promoters) − % rating 1-2 (Detractors)` — approximated from review ratings |
| **Source View** | `silver.reviews` (direct query, approved = TRUE) |
| **Available From** | MVP (Phase 1) |
| **Notes** | This is a proxy NPS based on star ratings, not a true NPS survey. True NPS requires a dedicated survey module. rating 5 = Promoter, 4 = Passive, 1-3 = Detractor. |

---

### Average Order Value (AOV)

| Field | Value |
|-------|-------|
| **Formula** | `SUM(net_revenue_brl) / COUNT(DISTINCT order_id)` |
| **Source View** | `gold.fact_orders` |
| **Available From** | MVP (Phase 1) |

---

### Repeat Purchase Rate

| Field | Value |
|-------|-------|
| **Formula** | `COUNT(customers with lifetime_orders > 1) / COUNT(DISTINCT customer_key) × 100` |
| **Source View** | `gold.dim_customer` |
| **Available From** | MVP (Phase 1) |

---

## Loyalty (FULL)

### Points Earn Rate

| Field | Value |
|-------|-------|
| **Formula** | `SUM(lifetime_earned) / COUNT(DISTINCT customer_key)` (average points earned per loyalty customer) |
| **Source View** | `gold.fact_loyalty` |
| **Available From** | FULL (Phase 4) |

---

### Points Redemption Rate

| Field | Value |
|-------|-------|
| **Formula** | `SUM(lifetime_redeemed) / SUM(lifetime_earned) × 100` |
| **Source View** | `gold.fact_loyalty` |
| **Available From** | FULL (Phase 4) |
| **Notes** | Low redemption rate may indicate poor points discoverability or low perceived value. |
