# AM Gummies — Database Implementation

**Project:** AM Gummies  
**DB Owner:** Artur Leao de Menezes Lobao  
**Platform:** Supabase (PostgreSQL 15+)  
**Architecture:** Medallion (Bronze → Silver → Gold)  

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                         DATA SOURCES                                │
│  Checkout · Frontend Tracker · Email Provider · Payment Gateway     │
│  Z-API (WhatsApp) · Anthropic Claude API                            │
└────────────────────────────┬────────────────────────────────────────┘
                             │ Edge Functions (real-time webhooks)
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│  BRONZE  schema: bronze                                             │
│  ─────────────────────────────────────────────────────────────────  │
│  Raw, append-only event log. Never updated. Source of truth.        │
│  Tables: raw_orders · raw_sessions · raw_email_events               │
│          raw_payment_events · raw_whatsapp_events · raw_ai_interactions│
└────────────────────────────┬────────────────────────────────────────┘
                             │ Edge Functions + Cron (clean & transform)
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│  SILVER  schema: silver                                             │
│  ─────────────────────────────────────────────────────────────────  │
│  Cleaned, typed, deduplicated. OLTP core. App reads/writes here.    │
│  MVP: customers · orders · order_items · products · subscriptions   │
│       leads · discount_codes · abandoned_carts · reviews            │
│       utm_sessions · email_sequences · email_events                 │
│  Full: customer_health_profiles · ai_recommendations · ai_chat_sessions│
│        loyalty_points · loyalty_transactions · referrals · bundles  │
│        stock_alerts                                                 │
│  RLS: enabled on all customer-facing tables                         │
└────────────────────────────┬────────────────────────────────────────┘
                             │ REFRESH MATERIALIZED VIEW (daily 06:00 BRT)
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│  GOLD  schema: gold                                                 │
│  ─────────────────────────────────────────────────────────────────  │
│  Star schema. Materialized views with unique indexes. Read-only.    │
│  Dims: dim_date · dim_customer · dim_product · dim_channel          │
│        dim_subscription · dim_health_profile                        │
│  Facts: fact_orders · fact_funnel_events · fact_email_performance   │
│         fact_ai_performance · fact_loyalty                          │
└────────────────────────────┬────────────────────────────────────────┘
                             │ Direct PostgreSQL connector (port 5432)
                             ▼
              ┌──────────────┴──────────────┐
              │   Power BI / Tableau        │
              └─────────────────────────────┘
```

---

## Migration Execution Order

Run these files in strict numbered order in the Supabase SQL Editor (or via `supabase db push`).

| File | Description | Phase |
|------|-------------|-------|
| `001_schemas.sql` | Creates bronze, silver, gold schemas | MVP |
| `002_bronze.sql` | Raw event tables — append-only | MVP |
| `003_silver_mvp.sql` | Core OLTP tables: customers, orders, products, subscriptions, etc. + triggers | MVP |
| `004_silver_full.sql` | Full product tables: health profiles, AI, loyalty, referrals, bundles | FULL |
| `005_gold_mvp.sql` | Gold materialized views: dims + facts for revenue and funnel + `refresh_gold_views()` | MVP |
| `006_gold_full.sql` | Gold full views: email, AI, loyalty + replaces `refresh_gold_views()` with full version | FULL |
| `007_rls.sql` | Row Level Security policies on all customer-facing silver tables | MVP+FULL |
| `008_seed_dim_date.sql` | Seeds gold.dim_date for 2024–2030, marks BR holidays | MVP |

### MVP-Only Run
To run MVP without Full Product tables, execute: **001 → 002 → 003 → 005 → 007 → 008**  
Skip 004 and 006. Migration 007 is safe in MVP-only mode (FULL table RLS wrapped in existence checks).

### Full Product Run
Execute all 8 files in order: **001 → 002 → 003 → 004 → 005 → 006 → 007 → 008**

---

## Connecting Power BI / Tableau

Use the Supabase direct database connection (not the REST API).

| Parameter | Value |
|-----------|-------|
| **Host** | Your Supabase project URL (e.g., `db.xxxxxxxxxxxx.supabase.co`) |
| **Port** | `5432` |
| **Database** | `postgres` |
| **Schema** | `gold` |
| **User** | `postgres` (or a dedicated read-only role) |
| **Password** | Your Supabase DB password |
| **SSL** | Required |

> In Supabase Dashboard → Project Settings → Database → Connection string. Use the **Direct connection** string (not the connection pooler) for BI tools.

**Recommended:** Create a dedicated read-only role for BI access:
```sql
CREATE ROLE bi_reader LOGIN PASSWORD 'strong_password';
GRANT USAGE ON SCHEMA gold TO bi_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA gold TO bi_reader;
ALTER DEFAULT PRIVILEGES IN SCHEMA gold GRANT SELECT ON TABLES TO bi_reader;
```

---

## Refreshing the Gold Layer

Run this in the Supabase SQL Editor or schedule via `pg_cron`:

```sql
SELECT refresh_gold_views();
```

Returns a confirmation message with timestamp:
```
All Gold views (MVP + FULL) refreshed at 2026-05-09 06:00:00+00
```

**Schedule with pg_cron (recommended):**
```sql
-- Enable pg_cron extension in Supabase Dashboard → Extensions first
SELECT cron.schedule(
    'refresh-gold-daily',
    '0 9 * * *',        -- 09:00 UTC = 06:00 BRT
    'SELECT refresh_gold_views()'
);
```

---

## pgvector (FULL only)

The `silver.customer_health_profiles` table uses a `vector(1536)` column for AI-powered customer similarity search. This requires the `pgvector` extension.

Enable in Supabase Dashboard → Extensions → Search "vector" → Enable.

If pgvector is not available, comment out the following in `004_silver_full.sql`:
- `CREATE EXTENSION IF NOT EXISTS vector;`
- `embedding vector(1536),`
- The `CREATE INDEX ... USING ivfflat` index at the bottom

---

## Data Dictionary

Full column-level documentation in `/catalog/`:

| File | Contents |
|------|----------|
| [`catalog/bronze.md`](catalog/bronze.md) | All Bronze raw tables |
| [`catalog/silver.md`](catalog/silver.md) | All Silver operational tables (MVP + FULL) |
| [`catalog/gold.md`](catalog/gold.md) | All Gold materialized views + dim_date |
| [`catalog/metrics.md`](catalog/metrics.md) | KPI definitions: MRR, ARR, LTV, CAC, Churn, and more |

Data lineage (source → transform → target): [`lineage/lineage.md`](lineage/lineage.md)

---

## Project Phases

| Phase | Scope | Migrations |
|-------|-------|------------|
| **MVP (Phase 1–3)** | Core checkout, subscriptions, email flows, UTM tracking, Gold dashboards | 001, 002, 003, 005, 007, 008 |
| **Full (Phase 4–5)** | AI recommendations, loyalty program, WhatsApp, health profiles, referrals | + 004, 006 |
