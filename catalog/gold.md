# Gold Layer — Data Catalog

**Layer:** Gold (Star Schema Analytical)
**Owner:** Artur Leao de Menezes Lobao
**Refresh:** Daily at 06:00 BRT via `SELECT refresh_gold_views();`
**Consumer:** Power BI, Tableau (direct PostgreSQL connector on schema: gold)
**Policy:** All Gold objects are MATERIALIZED VIEWs with UNIQUE INDEXes. Never written to directly by application — populated exclusively from silver and bronze.

---

## gold.dim_date

**Type:** TABLE (pre-seeded, not a materialized view)
**Description:** Calendar dimension spanning 2024–2030. Used as the date dimension in all fact table joins. is_holiday_br must be updated annually.
**Grain:** One row per calendar day.
**Source:** Seeded by `008_seed_dim_date.sql`. is_holiday_br updated manually each year.
**Refresh:** Static — update is_holiday_br annually.

| Column | Type | Description |
|--------|------|-------------|
| date_key | INT | Surrogate key in YYYYMMDD format (e.g., 20250509) |
| full_date | DATE | Calendar date |
| day | SMALLINT | Day of month (1–31) |
| month | SMALLINT | Month number (1–12) |
| month_name | TEXT | Month name (e.g., 'January') |
| quarter | SMALLINT | Quarter (1–4) |
| year | SMALLINT | 4-digit year |
| day_of_week | SMALLINT | Day of week: 1=Sunday, 7=Saturday |
| day_name | TEXT | Day name (e.g., 'Monday') |
| is_weekend | BOOLEAN | True for Saturday and Sunday |
| is_holiday_br | BOOLEAN | True for Brazilian national holidays |
| week_of_year | SMALLINT | ISO week number (1–53) |

---

## gold.dim_customer

**Type:** MATERIALIZED VIEW
**Description:** Customer dimension with computed LTV, segment classification, and first order date. Primary dimension for customer analytics.
**Grain:** One row per customer.
**Source:** silver.customers LEFT JOIN silver.orders
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** customer_key

| Column | Type | Description |
|--------|------|-------------|
| customer_key | UUID | Customer UUID (PK from silver.customers) |
| email | TEXT | Customer email |
| full_name | TEXT | Full name |
| city | TEXT | Customer city |
| state | CHAR(2) | Brazilian state code |
| acquisition_source | TEXT | First utm_source |
| segment | TEXT | 'VIP' (LTV ≥ R$2000), 'regular' (LTV ≥ R$500), 'churned' (no order in 90 days), 'new' |
| first_order_date | TIMESTAMPTZ | Date of first paid order |
| lifetime_orders | BIGINT | Count of paid orders |
| ltv_brl | NUMERIC | Lifetime revenue in BRL (paid orders only) |
| created_at | TIMESTAMPTZ | Customer registration date |

---

## gold.dim_product

**Type:** MATERIALIZED VIEW
**Description:** Product dimension with computed price tier. Used in revenue analysis and product performance dashboards.
**Grain:** One row per product.
**Source:** silver.products
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** product_key

| Column | Type | Description |
|--------|------|-------------|
| product_key | UUID | Product UUID (PK from silver.products) |
| sku | TEXT | Stock-keeping unit code |
| name | TEXT | Product display name |
| flavor | TEXT | Flavor variant |
| price_brl | NUMERIC(10,2) | Current price in BRL |
| price_tier | TEXT | 'premium' (≥ R$200), 'mid' (≥ R$100), 'entry' (< R$100) |
| active | BOOLEAN | Whether product is live on storefront |
| created_at | TIMESTAMPTZ | Product creation date |

---

## gold.dim_channel

**Type:** MATERIALIZED VIEW
**Description:** Marketing channel dimension derived from UTM parameters. channel_key is an MD5 hash of utm_source + utm_medium + utm_campaign — consistent across all fact tables for reliable joins.
**Grain:** One row per unique UTM combination.
**Source:** silver.utm_sessions
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** channel_key

| Column | Type | Description |
|--------|------|-------------|
| channel_key | UUID | MD5(utm_source \|\| utm_medium \|\| utm_campaign)::UUID — join key |
| utm_source | TEXT | UTM source or '(none)' |
| utm_medium | TEXT | UTM medium or '(none)' |
| utm_campaign | TEXT | UTM campaign or '(none)' |
| channel_group | TEXT | Derived grouping: 'paid','organic','email','whatsapp','direct' |

---

## gold.dim_subscription

**Type:** MATERIALIZED VIEW
**Description:** Subscription dimension with cohort month and months_active computed at refresh time. Used for cohort retention analysis.
**Grain:** One row per subscription.
**Source:** silver.subscriptions
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** subscription_key

| Column | Type | Description |
|--------|------|-------------|
| subscription_key | UUID | Subscription UUID (PK from silver.subscriptions) |
| customer_id | UUID | FK → gold.dim_customer.customer_key |
| product_id | UUID | FK → gold.dim_product.product_key |
| frequency | TEXT | 'monthly','bimonthly','quarterly' |
| status | TEXT | 'active','paused','cancelled' |
| cohort_month | CHAR(7) | 'YYYY-MM' of first subscription (for cohort analysis) |
| months_active | INT | Months since subscription creation (computed at refresh) |
| created_at | TIMESTAMPTZ | Subscription start date |

---

## gold.fact_orders

**Type:** MATERIALIZED VIEW
**Description:** Main revenue fact table. One row per order line item with net revenue after proportional discount allocation.
**Grain:** One row per product per order (order line item).
**Source:** silver.order_items JOIN silver.orders LEFT JOIN silver.utm_sessions
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** fact_order_item_id

| Column | Type | Description |
|--------|------|-------------|
| fact_order_item_id | UUID | Line item UUID (PK) |
| order_id | UUID | Order UUID |
| customer_key | UUID | FK → gold.dim_customer.customer_key |
| product_key | UUID | FK → gold.dim_product.product_key |
| date_key | INT | FK → gold.dim_date.date_key (YYYYMMDD, Sao Paulo TZ) |
| channel_key | UUID | FK → gold.dim_channel.channel_key |
| subscription_key | UUID | FK → gold.dim_subscription.subscription_key (null for one-off) |
| qty | INT | Quantity ordered |
| unit_price | NUMERIC(10,2) | Price per unit at purchase time |
| gross_revenue_brl | NUMERIC | qty × unit_price |
| discount_allocated_brl | NUMERIC | Proportional discount share for this line item |
| net_revenue_brl | NUMERIC | gross_revenue_brl − discount_allocated_brl |
| status | TEXT | Order status at refresh time |
| is_first_order | BOOLEAN | True for customer's first paid order |
| is_subscription_order | BOOLEAN | True if order belongs to a subscription |
| created_at | TIMESTAMPTZ | Order creation timestamp |

---

## gold.fact_funnel_events

**Type:** MATERIALIZED VIEW
**Description:** Funnel event fact for conversion funnel analysis. channel_key uses the same MD5 formula as dim_channel for reliable joins.
**Grain:** One row per session event from bronze.raw_sessions.
**Source:** bronze.raw_sessions (UTM data embedded in the raw row)
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** event_id

| Column | Type | Description |
|--------|------|-------------|
| event_id | BIGINT | Raw session event ID (PK) |
| session_id | TEXT | Browser session identifier |
| channel_key | UUID | MD5(utm_source \|\| medium \|\| campaign)::UUID — joins to dim_channel |
| date_key | INT | FK → gold.dim_date.date_key (YYYYMMDD, Sao Paulo TZ) |
| event_type | TEXT | 'pageview','add_cart','checkout_start','purchase','abandon' |
| occurred_at | TIMESTAMPTZ | When event happened |

---

## gold.fact_email_performance

**Type:** MATERIALIZED VIEW
**Description:** [FULL] Email performance aggregated by sequence step. Used for CRM optimization and email A/B testing.
**Grain:** One row per email sequence step (aggregated across all recipients).
**Source:** silver.email_sequence_steps JOIN silver.email_sequences LEFT JOIN silver.email_events
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** sequence_step_key

| Column | Type | Description |
|--------|------|-------------|
| sequence_step_key | UUID | Email sequence step UUID (PK) |
| sequence_name | TEXT | Parent sequence name |
| sequence_trigger | TEXT | Trigger type for parent sequence |
| order_index | SMALLINT | Step position in sequence |
| subject | TEXT | Email subject line |
| sent_count | BIGINT | Total emails sent for this step |
| opened_count | BIGINT | Total opens |
| clicked_count | BIGINT | Total clicks |
| unsub_count | BIGINT | Total unsubscribes |
| open_rate_pct | NUMERIC | opened / sent × 100 |
| ctr_pct | NUMERIC | clicked / sent × 100 |

---

## gold.fact_ai_performance

**Type:** MATERIALIZED VIEW
**Description:** [FULL] AI recommendation outcomes — tracks acceptance rate, conversion, and revenue attributed per recommendation.
**Grain:** One row per recommendation.
**Source:** silver.ai_recommendations LEFT JOIN silver.orders
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** recommendation_id

| Column | Type | Description |
|--------|------|-------------|
| recommendation_id | UUID | Recommendation UUID (PK) |
| customer_key | UUID | FK → gold.dim_customer.customer_key |
| product_key | UUID | FK → gold.dim_product.product_key |
| date_key | INT | FK → gold.dim_date.date_key (generated_at date) |
| confidence_score | NUMERIC(4,3) | Model confidence 0.000–1.000 |
| accepted | BOOLEAN | null=pending, true=purchased, false=dismissed |
| converted | BOOLEAN | True if recommendation resulted in an order |
| revenue_attributed_brl | NUMERIC | Revenue from resulting order (0 if not converted) |
| generated_at | TIMESTAMPTZ | When recommendation was generated |

---

## gold.dim_health_profile

**Type:** MATERIALIZED VIEW
**Description:** [FULL] Customer health profile dimension. Goals and restrictions are flattened from arrays to CSV strings for BI compatibility.
**Grain:** One row per customer with a health profile.
**Source:** silver.customer_health_profiles
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** customer_key

| Column | Type | Description |
|--------|------|-------------|
| customer_key | UUID | FK → gold.dim_customer.customer_key |
| age_range | TEXT | Age bracket: '18-25','26-35','36-45','46-55','55+' |
| activity_level | TEXT | 'sedentary','light','moderate','active','athlete' |
| goals_csv | TEXT | Goals flattened to CSV (e.g., 'energy, focus, immunity') |
| restrictions_csv | TEXT | Dietary restrictions flattened to CSV |
| goals_count | INT | Number of selected goals |
| created_at | TIMESTAMPTZ | Profile creation date |

---

## gold.fact_loyalty

**Type:** MATERIALIZED VIEW
**Description:** [FULL] Loyalty program summary per customer — current balance, lifetime stats, and event counts.
**Grain:** One row per customer with loyalty points.
**Source:** silver.loyalty_points LEFT JOIN silver.loyalty_transactions
**Refresh:** Daily 06:00 BRT (CONCURRENTLY)
**Unique Index:** customer_key

| Column | Type | Description |
|--------|------|-------------|
| customer_key | UUID | FK → gold.dim_customer.customer_key |
| current_balance | INT | Current spendable point balance |
| lifetime_earned | INT | Total points ever earned |
| lifetime_redeemed | INT | Total points ever redeemed |
| earn_events | BIGINT | Count of earn transactions |
| redeem_events | BIGINT | Count of redeem transactions |
| updated_at | TIMESTAMPTZ | Last balance update |
