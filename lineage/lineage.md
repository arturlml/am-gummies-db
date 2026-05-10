# Data Lineage — AM Gummies

**Owner:** Artur Leao de Menezes Lobao
**Updated:** 2026-05-09
**Architecture:** Bronze (raw) → Silver (operational) → Gold (analytical)

All data flows downward. Bronze is never written to by Silver or Gold. Silver is never written to by Gold.

---

## Lineage Table

| Target Table / View | Source Table(s) | Transform Type | Logic Summary | Trigger |
|---------------------|-----------------|----------------|---------------|---------|
| `bronze.raw_orders` | Checkout frontend / subscription billing | Append | Full raw payload stored as-is in JSONB | Edge Function on checkout completion or billing event |
| `bronze.raw_sessions` | Frontend JS tracker | Append | One row per user event (pageview, add_cart, etc.) | Edge Function called from frontend on each event |
| `bronze.raw_email_events` | Email provider webhook (Klaviyo/Brevo) | Append + dedup | UNIQUE on provider_event_id prevents duplicate delivery | Edge Function on email provider webhook |
| `bronze.raw_payment_events` | Payment gateway webhook (Stripe/Pagar.me) | Append | Full gateway payload stored as-is | Edge Function on payment gateway webhook |
| `bronze.raw_whatsapp_events` | Z-API webhook | Append | Inbound and outbound messages captured | Edge Function on Z-API webhook |
| `bronze.raw_ai_interactions` | Application code (Anthropic API calls) | Append | Logged after each Claude API call | App code post-API-call hook |
| `silver.leads` | Frontend lead capture forms | Insert/Update | Email dedup on UNIQUE constraint | Edge Function on form submission |
| `silver.customers` | `bronze.raw_orders` payload | Clean + type | Parse payload JSONB, validate fields, deduplicate on email | Edge Function on payment confirmed webhook |
| `silver.orders` | `bronze.raw_orders` | Clean + type + enrich | Parse payload JSONB, validate status, set is_first_order via trigger | Edge Function on payment webhook |
| `silver.order_items` | `bronze.raw_orders` payload | Normalize | Extract line items array from payload JSONB into relational rows | Edge Function on payment webhook |
| `silver.email_events` | `bronze.raw_email_events` | Deduplicate + enrich | Match provider_event_id, resolve customer_id from email lookup, resolve sequence_step_id | Edge Function on email provider webhook |
| `silver.utm_sessions` | `bronze.raw_sessions` | Aggregate | First event per session_id, derive channel_group from utm_source/medium logic | Edge Function on session start event |
| `silver.abandoned_carts` | `bronze.raw_sessions` | Detect + flag | Sessions with add_cart but no purchase event after 30 min window | Cron Edge Function every 30 min |
| `silver.subscriptions` | `silver.orders` (subscription orders) | Insert | Created when a subscription order is placed; cohort_month set by trigger | Edge Function post-order creation |
| `silver.customer_health_profiles` | Onboarding survey form | Insert + embedding | Survey answers stored; Claude API generates 1536-dim embedding | Edge Function on survey completion |
| `silver.ai_recommendations` | Claude API + `silver.customer_health_profiles` | Generate + store | Claude generates recommendations based on health profile; accepted updated when customer acts | App code on product recommendation request |
| `silver.loyalty_transactions` | `silver.orders` (paid) | Insert | Earn points on purchase (e.g., 1 point per R$1 spent) | Edge Function post-order paid |
| `silver.loyalty_points` | `silver.loyalty_transactions` | Trigger-maintained | Balance = SUM(points_delta) per customer — updated by trigger on each insert | Trigger `trg_update_loyalty_balance` |
| `gold.dim_customer` | `silver.customers` + `silver.orders` | Aggregate | LTV sum, segment CASE (VIP/regular/churned/new), first_order_date | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.dim_product` | `silver.products` | Select + compute | price_tier derived from price_brl bands | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.dim_channel` | `silver.utm_sessions` | Distinct + hash | MD5(utm_source \|\| medium \|\| campaign)::UUID as surrogate key | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.dim_subscription` | `silver.subscriptions` | Compute | months_active = EXTRACT MONTH FROM AGE(NOW(), created_at) | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.fact_orders` | `silver.order_items` + `silver.orders` + `silver.utm_sessions` | Join + calculate | net_revenue = gross − discount_allocated (proportional per line item), channel_key from MD5 | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.fact_funnel_events` | `bronze.raw_sessions` | Select + hash | All raw session events with channel_key from MD5 of embedded UTM params | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.dim_health_profile` | `silver.customer_health_profiles` | Flatten | Arrays (goals, restrictions) converted to CSV strings for BI compatibility | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.fact_email_performance` | `silver.email_sequence_steps` + `silver.email_sequences` + `silver.email_events` | Aggregate | Counts per event_type, compute open_rate_pct and ctr_pct | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.fact_ai_performance` | `silver.ai_recommendations` + `silver.orders` | Join | revenue_attributed from resulting_order_id, converted flag | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |
| `gold.fact_loyalty` | `silver.loyalty_points` + `silver.loyalty_transactions` | Aggregate | Balance + lifetime stats + event counts per customer | `REFRESH MATERIALIZED VIEW CONCURRENTLY` daily 06:00 BRT |

---

## Flow Diagram

```
External Sources
│
├── Checkout frontend ──────────────────────────────────────┐
├── Frontend JS tracker ─────────────────────────────────── │
├── Email provider webhook (Klaviyo/Brevo) ────────────────  │
├── Payment gateway webhook (Stripe/Pagar.me) ─────────────  │
├── Z-API webhook (WhatsApp) ──────────────────────────────  │
└── Anthropic Claude API ──────────────────────────────────  │
                                                             ▼
                                                    ┌──────────────┐
                                                    │    BRONZE    │
                                                    │  (raw append)│
                                                    └──────┬───────┘
                                                           │
                                              Edge Functions / Cron
                                                           │
                                                           ▼
                                                    ┌──────────────┐
                                                    │    SILVER    │
                                                    │  (OLTP core) │
                                                    └──────┬───────┘
                                                           │
                                              REFRESH MATERIALIZED VIEW
                                               (daily 06:00 BRT)
                                                           │
                                                           ▼
                                                    ┌──────────────┐
                                                    │     GOLD     │
                                                    │ (star schema)│
                                                    └──────┬───────┘
                                                           │
                                                  Direct PostgreSQL
                                                    (port 5432)
                                                           │
                                            ┌──────────────┴──────────────┐
                                            ▼                             ▼
                                        Power BI                      Tableau
```

---

## Trigger Map

| Trigger | Table | Event | Action |
|---------|-------|-------|--------|
| `trg_set_is_first_order` | `silver.orders` | BEFORE INSERT | Sets `is_first_order = TRUE` if no prior paid orders exist for customer |
| `trg_set_subscription_cohort` | `silver.subscriptions` | BEFORE INSERT | Sets `cohort_month = TO_CHAR(NOW(), 'YYYY-MM')` |
| `trg_update_loyalty_balance` | `silver.loyalty_transactions` | AFTER INSERT | Upserts `silver.loyalty_points` balance for the customer |
| `trg_customers_updated_at` | `silver.customers` | BEFORE UPDATE | Sets `updated_at = NOW()` |
| `trg_products_updated_at` | `silver.products` | BEFORE UPDATE | Sets `updated_at = NOW()` |
| `trg_orders_updated_at` | `silver.orders` | BEFORE UPDATE | Sets `updated_at = NOW()` |
| `trg_subscriptions_updated_at` | `silver.subscriptions` | BEFORE UPDATE | Sets `updated_at = NOW()` |
| `trg_health_profiles_updated_at` | `silver.customer_health_profiles` | BEFORE UPDATE | Sets `updated_at = NOW()` |
| `trg_ai_chat_sessions_updated_at` | `silver.ai_chat_sessions` | BEFORE UPDATE | Sets `updated_at = NOW()` |
