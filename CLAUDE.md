# AM Gummies — Database Implementation Spec
# FOR CLAUDE CODE: Read this file fully before executing anything.

## MISSION
Implement the complete AM Gummies Supabase database from scratch:
- Medallion architecture (Bronze → Silver → Gold)
- All migration SQL files
- Data lineage documentation
- Row Level Security policies
- Seed data (dim_date)
- Data catalog markdown files

## EXECUTION ORDER — Follow exactly, do not skip steps.

1. Create folder structure
2. Run migrations in numbered order
3. Generate catalog files
4. Validate everything

---

## STEP 1 — Create folder structure

```
am-gummies-db/
├── CLAUDE.md                    ← this file
├── README.md
├── migrations/
│   ├── 001_schemas.sql
│   ├── 002_bronze.sql
│   ├── 003_silver_mvp.sql
│   ├── 004_silver_full.sql
│   ├── 005_gold_mvp.sql
│   ├── 006_gold_full.sql
│   ├── 007_rls.sql
│   └── 008_seed_dim_date.sql
├── catalog/
│   ├── bronze.md
│   ├── silver.md
│   ├── gold.md
│   └── metrics.md
└── lineage/
    └── lineage.md
```

Create all folders and empty files first, then populate each one.

---

## STEP 2 — Write migration files

### migrations/001_schemas.sql
```sql
-- AM Gummies: Create schemas
-- Run first. All other migrations depend on this.

CREATE SCHEMA IF NOT EXISTS bronze;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;

COMMENT ON SCHEMA bronze IS 'Raw ingestion layer. Append-only. No transformations. Source of truth.';
COMMENT ON SCHEMA silver IS 'Cleaned, typed, deduplicated operational data. OLTP core.';
COMMENT ON SCHEMA gold IS 'Star schema analytical layer. Materialized views. Consumed by Power BI / Tableau.';
```

---

### migrations/002_bronze.sql
```sql
-- AM Gummies: Bronze layer
-- Raw events. Append-only. Never update or delete rows.
-- Phase: MVP tables marked with -- [MVP], Full Product marked with -- [FULL]

-- [MVP] Raw order events from checkout
CREATE TABLE IF NOT EXISTS bronze.raw_orders (
    id              BIGSERIAL PRIMARY KEY,
    session_id      TEXT NOT NULL,
    source          TEXT,                        -- 'checkout', 'subscription_renewal', etc.
    payload         JSONB NOT NULL,              -- full raw payload from frontend/API
    ingested_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_orders IS 'Raw order events. Source: checkout frontend via Edge Function. Append-only.';

-- [MVP] Raw web session and funnel events
CREATE TABLE IF NOT EXISTS bronze.raw_sessions (
    id              BIGSERIAL PRIMARY KEY,
    session_id      TEXT NOT NULL,
    event_type      TEXT NOT NULL,               -- 'pageview','add_cart','checkout_start','purchase','abandon'
    page_url        TEXT,
    utm_source      TEXT,
    utm_medium      TEXT,
    utm_campaign    TEXT,
    utm_content     TEXT,
    utm_term        TEXT,
    referrer        TEXT,
    payload         JSONB,                       -- additional event properties
    occurred_at     TIMESTAMPTZ NOT NULL,
    ingested_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_sessions IS 'Raw funnel events per session. Source: frontend tracker via Edge Function. Append-only.';

-- [MVP] Email provider webhook events (Klaviyo / Brevo)
CREATE TABLE IF NOT EXISTS bronze.raw_email_events (
    id                  BIGSERIAL PRIMARY KEY,
    provider_event_id   TEXT UNIQUE NOT NULL,    -- dedup key from provider
    event_type          TEXT NOT NULL,           -- 'sent','opened','clicked','unsubscribed','bounced'
    email               TEXT NOT NULL,
    sequence_step_id    BIGINT,                  -- nullable, maps to silver.email_sequence_steps
    payload             JSONB,
    occurred_at         TIMESTAMPTZ NOT NULL,
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_email_events IS 'Raw email events from provider webhook. Append-only.';

-- [MVP] Payment gateway webhook events (Stripe or Pagar.me)
CREATE TABLE IF NOT EXISTS bronze.raw_payment_events (
    id              BIGSERIAL PRIMARY KEY,
    payment_id      TEXT NOT NULL,               -- gateway transaction ID
    status          TEXT NOT NULL,               -- 'pending','paid','failed','refunded','disputed'
    amount_brl      NUMERIC(10,2) NOT NULL,
    customer_email  TEXT,
    payload         JSONB NOT NULL,              -- full gateway payload
    occurred_at     TIMESTAMPTZ NOT NULL,
    ingested_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_payment_events IS 'Raw payment events from gateway webhook. Append-only.';

-- [FULL] WhatsApp inbound/outbound messages via Z-API
CREATE TABLE IF NOT EXISTS bronze.raw_whatsapp_events (
    id              BIGSERIAL PRIMARY KEY,
    phone           TEXT NOT NULL,
    direction       TEXT NOT NULL CHECK (direction IN ('inbound','outbound')),
    message_body    TEXT,
    payload         JSONB,
    occurred_at     TIMESTAMPTZ NOT NULL,
    ingested_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_whatsapp_events IS '[FULL] Raw WhatsApp messages via Z-API webhook. Append-only.';

-- [FULL] AI recommendation and chat interaction events
CREATE TABLE IF NOT EXISTS bronze.raw_ai_interactions (
    id                  BIGSERIAL PRIMARY KEY,
    customer_id         UUID,                    -- nullable if pre-auth
    interaction_type    TEXT NOT NULL,           -- 'recommendation','chat','onboarding'
    model               TEXT NOT NULL,           -- e.g. 'claude-sonnet-4-20250514'
    prompt_tokens       INT,
    completion_tokens   INT,
    prompt_summary      TEXT,
    response_summary    TEXT,
    payload             JSONB,
    occurred_at         TIMESTAMPTZ NOT NULL,
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_ai_interactions IS '[FULL] Raw AI interaction events. Append-only.';

-- Indexes for query performance
CREATE INDEX IF NOT EXISTS idx_raw_orders_session ON bronze.raw_orders(session_id);
CREATE INDEX IF NOT EXISTS idx_raw_sessions_session ON bronze.raw_sessions(session_id);
CREATE INDEX IF NOT EXISTS idx_raw_sessions_event ON bronze.raw_sessions(event_type);
CREATE INDEX IF NOT EXISTS idx_raw_email_events_email ON bronze.raw_email_events(email);
CREATE INDEX IF NOT EXISTS idx_raw_payment_events_payment ON bronze.raw_payment_events(payment_id);
```

---

### migrations/003_silver_mvp.sql
```sql
-- AM Gummies: Silver layer — MVP tables (launch scope)
-- Cleaned, typed, deduplicated. OLTP core. Application reads/writes here.

-- Enable UUID generation
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- [MVP] Leads: email captured before purchase
CREATE TABLE IF NOT EXISTS silver.leads (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    email           TEXT UNIQUE NOT NULL,
    name            TEXT,
    source          TEXT,                        -- utm_source or 'organic'
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    converted_at    TIMESTAMPTZ                  -- set when lead becomes customer
);
COMMENT ON TABLE silver.leads IS 'Email leads captured pre-purchase. Grain: one row per email address.';

-- [MVP] Customers: registered buyers
CREATE TABLE IF NOT EXISTS silver.customers (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    email           TEXT UNIQUE NOT NULL,
    full_name       TEXT NOT NULL,
    phone           TEXT,
    cpf             TEXT UNIQUE,                 -- Brazilian CPF, nullable for guest checkout
    city            TEXT,
    state           CHAR(2),                     -- BR state code: SP, RJ, etc.
    acquisition_source TEXT,                     -- first utm_source
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.customers IS 'Registered customers. Grain: one row per customer. CPF unique when provided.';

-- [MVP] Products: catalog
CREATE TABLE IF NOT EXISTS silver.products (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name            TEXT NOT NULL,
    sku             TEXT UNIQUE NOT NULL,
    flavor          TEXT,
    description     TEXT,
    price_brl       NUMERIC(10,2) NOT NULL,
    stock_qty       INT NOT NULL DEFAULT 0,
    active          BOOLEAN NOT NULL DEFAULT TRUE,
    images          TEXT[],                      -- array of storage URLs
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.products IS 'Product catalog. Grain: one row per SKU.';

-- [MVP] Discount codes
CREATE TABLE IF NOT EXISTS silver.discount_codes (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    code            TEXT UNIQUE NOT NULL,
    type            TEXT NOT NULL CHECK (type IN ('percent','fixed')),
    value           NUMERIC(10,2) NOT NULL,      -- % or BRL
    max_uses        INT,                         -- null = unlimited
    uses_count      INT NOT NULL DEFAULT 0,
    expires_at      TIMESTAMPTZ,
    active          BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.discount_codes IS 'Promo and recovery discount codes.';

-- [MVP] Subscriptions
CREATE TABLE IF NOT EXISTS silver.subscriptions (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id         UUID NOT NULL REFERENCES silver.customers(id),
    product_id          UUID NOT NULL REFERENCES silver.products(id),
    frequency           TEXT NOT NULL CHECK (frequency IN ('monthly','bimonthly','quarterly')),
    status              TEXT NOT NULL CHECK (status IN ('active','paused','cancelled')) DEFAULT 'active',
    discount_code_id    UUID REFERENCES silver.discount_codes(id),
    next_billing_date   DATE NOT NULL,
    cohort_month        CHAR(7),                 -- 'YYYY-MM' of first subscription
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.subscriptions IS 'Recurring subscription contracts. Grain: one row per subscription.';

-- [MVP] Orders
CREATE TABLE IF NOT EXISTS silver.orders (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id         UUID NOT NULL REFERENCES silver.customers(id),
    subscription_id     UUID REFERENCES silver.subscriptions(id),    -- null for one-off orders
    discount_code_id    UUID REFERENCES silver.discount_codes(id),
    total_brl           NUMERIC(10,2) NOT NULL,
    discount_brl        NUMERIC(10,2) NOT NULL DEFAULT 0,
    status              TEXT NOT NULL CHECK (status IN ('pending','paid','shipped','delivered','refunded','cancelled')) DEFAULT 'pending',
    payment_method      TEXT,                    -- 'credit_card','pix','boleto'
    payment_id          TEXT,                    -- gateway transaction reference
    is_first_order      BOOLEAN NOT NULL DEFAULT FALSE,
    session_id          TEXT,                    -- links to bronze.raw_sessions
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.orders IS 'Purchase records. Grain: one row per order. is_first_order set by trigger.';

-- [MVP] Order line items
CREATE TABLE IF NOT EXISTS silver.order_items (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    order_id        UUID NOT NULL REFERENCES silver.orders(id),
    product_id      UUID NOT NULL REFERENCES silver.products(id),
    qty             INT NOT NULL DEFAULT 1,
    unit_price      NUMERIC(10,2) NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.order_items IS 'Order line items. Grain: one row per product per order.';

-- [MVP] Abandoned carts
CREATE TABLE IF NOT EXISTS silver.abandoned_carts (
    id                      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    session_id              TEXT NOT NULL,
    customer_id             UUID REFERENCES silver.customers(id),     -- null if not logged in
    email                   TEXT,                                     -- captured at checkout step 1
    items                   JSONB NOT NULL,                           -- [{product_id, qty, unit_price}]
    total_brl               NUMERIC(10,2),
    abandoned_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    recovery_email_sent_at  TIMESTAMPTZ,
    recovered_at            TIMESTAMPTZ,
    recovered_order_id      UUID REFERENCES silver.orders(id)
);
COMMENT ON TABLE silver.abandoned_carts IS 'Carts abandoned mid-checkout. Email captured at step 1 for recovery flow.';

-- [MVP] Reviews
CREATE TABLE IF NOT EXISTS silver.reviews (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id     UUID NOT NULL REFERENCES silver.customers(id),
    product_id      UUID NOT NULL REFERENCES silver.products(id),
    rating          SMALLINT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    body            TEXT,
    approved        BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.reviews IS 'Customer product reviews. Approved flag controls public visibility.';

-- [MVP] UTM session attribution
CREATE TABLE IF NOT EXISTS silver.utm_sessions (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    session_id          TEXT UNIQUE NOT NULL,
    utm_source          TEXT,
    utm_medium          TEXT,
    utm_campaign        TEXT,
    utm_content         TEXT,
    utm_term            TEXT,
    landing_page        TEXT,
    channel_group       TEXT,                    -- derived: 'paid','organic','email','whatsapp','direct'
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    converted_order_id  UUID REFERENCES silver.orders(id)            -- set when session converts
);
COMMENT ON TABLE silver.utm_sessions IS 'UTM attribution per session. channel_group is derived from utm_source/medium.';

-- [MVP] Email automation sequences
CREATE TABLE IF NOT EXISTS silver.email_sequences (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name        TEXT NOT NULL,
    trigger     TEXT NOT NULL CHECK (trigger IN ('abandoned_cart','post_purchase','win_back','onboarding','re_engagement')),
    active      BOOLEAN NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.email_sequences IS 'CRM email automation sequences. trigger defines when they fire.';

-- [MVP] Steps within each email sequence
CREATE TABLE IF NOT EXISTS silver.email_sequence_steps (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    sequence_id     UUID NOT NULL REFERENCES silver.email_sequences(id),
    order_index     SMALLINT NOT NULL,           -- execution order: 1, 2, 3...
    delay_hours     INT NOT NULL DEFAULT 0,      -- hours after previous step
    subject         TEXT NOT NULL,
    body_html       TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.email_sequence_steps IS 'Individual steps within email sequences.';

-- [MVP] Per-customer email event log
CREATE TABLE IF NOT EXISTS silver.email_events (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id         UUID REFERENCES silver.customers(id),
    lead_id             UUID REFERENCES silver.leads(id),            -- if not yet customer
    sequence_step_id    UUID REFERENCES silver.email_sequence_steps(id),
    event_type          TEXT NOT NULL CHECK (event_type IN ('sent','opened','clicked','unsubscribed','bounced')),
    occurred_at         TIMESTAMPTZ NOT NULL,
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.email_events IS 'Email events per customer. Sourced from bronze.raw_email_events.';

-- Trigger: auto-set is_first_order
CREATE OR REPLACE FUNCTION silver.set_is_first_order()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM silver.orders
        WHERE customer_id = NEW.customer_id
          AND status = 'paid'
          AND id != NEW.id
    ) THEN
        NEW.is_first_order := TRUE;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_set_is_first_order ON silver.orders;
CREATE TRIGGER trg_set_is_first_order
    BEFORE INSERT ON silver.orders
    FOR EACH ROW EXECUTE FUNCTION silver.set_is_first_order();

-- Trigger: auto-set subscription cohort_month
CREATE OR REPLACE FUNCTION silver.set_subscription_cohort()
RETURNS TRIGGER AS $$
BEGIN
    NEW.cohort_month := TO_CHAR(NOW(), 'YYYY-MM');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_set_subscription_cohort ON silver.subscriptions;
CREATE TRIGGER trg_set_subscription_cohort
    BEFORE INSERT ON silver.subscriptions
    FOR EACH ROW EXECUTE FUNCTION silver.set_subscription_cohort();

-- Indexes
CREATE INDEX IF NOT EXISTS idx_customers_email ON silver.customers(email);
CREATE INDEX IF NOT EXISTS idx_orders_customer ON silver.orders(customer_id);
CREATE INDEX IF NOT EXISTS idx_orders_status ON silver.orders(status);
CREATE INDEX IF NOT EXISTS idx_orders_created ON silver.orders(created_at);
CREATE INDEX IF NOT EXISTS idx_order_items_order ON silver.order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_subscriptions_customer ON silver.subscriptions(customer_id);
CREATE INDEX IF NOT EXISTS idx_subscriptions_status ON silver.subscriptions(status);
CREATE INDEX IF NOT EXISTS idx_abandoned_carts_session ON silver.abandoned_carts(session_id);
CREATE INDEX IF NOT EXISTS idx_utm_sessions_session ON silver.utm_sessions(session_id);
```

---

### migrations/004_silver_full.sql
```sql
-- AM Gummies: Silver layer — Full Product tables (Phase 4-5)
-- Run after 003_silver_mvp.sql

-- [FULL] Customer health profile (onboarding survey)
CREATE TABLE IF NOT EXISTS silver.customer_health_profiles (
    id                      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id             UUID UNIQUE NOT NULL REFERENCES silver.customers(id),
    goals                   TEXT[],              -- ['energy','focus','immunity','weight_management']
    dietary_restrictions    TEXT[],              -- ['vegan','gluten_free','no_soy']
    age_range               TEXT,                -- '18-25','26-35','36-45','46-55','55+'
    activity_level          TEXT CHECK (activity_level IN ('sedentary','light','moderate','active','athlete')),
    onboarding_answers      JSONB,               -- full survey payload
    embedding               vector(1536),        -- pgvector: customer profile embedding
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.customer_health_profiles IS '[FULL] Customer health profile from onboarding survey. Includes pgvector embedding.';

-- [FULL] AI product recommendations
CREATE TABLE IF NOT EXISTS silver.ai_recommendations (
    id                      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id             UUID NOT NULL REFERENCES silver.customers(id),
    recommended_product_id  UUID NOT NULL REFERENCES silver.products(id),
    reasoning_text          TEXT,                -- human-readable explanation
    confidence_score        NUMERIC(4,3),        -- 0.000 to 1.000
    generated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    accepted                BOOLEAN,             -- null=not acted on, true=bought, false=dismissed
    resulting_order_id      UUID REFERENCES silver.orders(id)
);
COMMENT ON TABLE silver.ai_recommendations IS '[FULL] AI-generated recommendations. accepted tracks conversion.';

-- [FULL] AI chat sessions
CREATE TABLE IF NOT EXISTS silver.ai_chat_sessions (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id     UUID REFERENCES silver.customers(id),
    session_type    TEXT CHECK (session_type IN ('onboarding','recommendation','support','general')),
    messages        JSONB NOT NULL DEFAULT '[]', -- [{role, content, timestamp}]
    total_tokens    INT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.ai_chat_sessions IS '[FULL] Full AI conversation history per customer session.';

-- [FULL] Loyalty points balance
CREATE TABLE IF NOT EXISTS silver.loyalty_points (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id         UUID UNIQUE NOT NULL REFERENCES silver.customers(id),
    balance             INT NOT NULL DEFAULT 0,
    lifetime_earned     INT NOT NULL DEFAULT 0,
    lifetime_redeemed   INT NOT NULL DEFAULT 0,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.loyalty_points IS '[FULL] Points balance per customer. Updated by loyalty_transactions trigger.';

-- [FULL] Loyalty point transactions
CREATE TABLE IF NOT EXISTS silver.loyalty_transactions (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id     UUID NOT NULL REFERENCES silver.customers(id),
    order_id        UUID REFERENCES silver.orders(id),
    type            TEXT NOT NULL CHECK (type IN ('earned','redeemed','expired','bonus')),
    points_delta    INT NOT NULL,                -- positive=earn, negative=redeem
    description     TEXT,
    occurred_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.loyalty_transactions IS '[FULL] Points earned/redeemed per event. Grain: one row per transaction.';

-- [FULL] Referral program
CREATE TABLE IF NOT EXISTS silver.referrals (
    id                      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    referrer_customer_id    UUID NOT NULL REFERENCES silver.customers(id),
    referred_email          TEXT NOT NULL,
    referred_customer_id    UUID REFERENCES silver.customers(id),    -- set on conversion
    converted_at            TIMESTAMPTZ,
    reward_issued           BOOLEAN NOT NULL DEFAULT FALSE,
    reward_order_id         UUID REFERENCES silver.orders(id),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.referrals IS '[FULL] Referral tracking. reward_issued set after referred customer first purchase.';

-- [FULL] Product bundles
CREATE TABLE IF NOT EXISTS silver.bundles (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name            TEXT NOT NULL,
    product_ids     UUID[] NOT NULL,             -- array of silver.products.id
    discount_pct    NUMERIC(5,2) NOT NULL,       -- e.g. 10.00 = 10%
    active          BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.bundles IS '[FULL] Product bundle definitions with bundle discount.';

-- [FULL] Stock alerts
CREATE TABLE IF NOT EXISTS silver.stock_alerts (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    product_id      UUID NOT NULL REFERENCES silver.products(id),
    alert_type      TEXT NOT NULL CHECK (alert_type IN ('low_stock','out_of_stock','restock')),
    qty_at_alert    INT NOT NULL,
    threshold       INT,                         -- qty that triggered the alert
    resolved        BOOLEAN NOT NULL DEFAULT FALSE,
    occurred_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE silver.stock_alerts IS '[FULL] Stock level alerts. Triggered by product stock_qty changes.';

-- Trigger: auto-update loyalty_points balance
CREATE OR REPLACE FUNCTION silver.update_loyalty_balance()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO silver.loyalty_points (customer_id, balance, lifetime_earned, lifetime_redeemed)
    VALUES (
        NEW.customer_id,
        GREATEST(0, NEW.points_delta),
        CASE WHEN NEW.points_delta > 0 THEN NEW.points_delta ELSE 0 END,
        CASE WHEN NEW.points_delta < 0 THEN ABS(NEW.points_delta) ELSE 0 END
    )
    ON CONFLICT (customer_id) DO UPDATE SET
        balance          = silver.loyalty_points.balance + NEW.points_delta,
        lifetime_earned  = silver.loyalty_points.lifetime_earned + CASE WHEN NEW.points_delta > 0 THEN NEW.points_delta ELSE 0 END,
        lifetime_redeemed= silver.loyalty_points.lifetime_redeemed + CASE WHEN NEW.points_delta < 0 THEN ABS(NEW.points_delta) ELSE 0 END,
        updated_at       = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_update_loyalty_balance ON silver.loyalty_transactions;
CREATE TRIGGER trg_update_loyalty_balance
    AFTER INSERT ON silver.loyalty_transactions
    FOR EACH ROW EXECUTE FUNCTION silver.update_loyalty_balance();

-- Indexes
CREATE INDEX IF NOT EXISTS idx_ai_recommendations_customer ON silver.ai_recommendations(customer_id);
CREATE INDEX IF NOT EXISTS idx_loyalty_transactions_customer ON silver.loyalty_transactions(customer_id);
CREATE INDEX IF NOT EXISTS idx_referrals_referrer ON silver.referrals(referrer_customer_id);
```

---

### migrations/005_gold_mvp.sql
```sql
-- AM Gummies: Gold layer — MVP materialized views (Star Schema)
-- Consumed by Power BI / Tableau via direct PostgreSQL connector.
-- IMPORTANT: Always use MATERIALIZED VIEW, not plain VIEW. Power BI/Tableau perform better on physical tables.
-- Refresh: run REFRESH MATERIALIZED VIEW CONCURRENTLY on each view daily at 06:00 BRT.

-- DIM: Calendar dimension (pre-seeded by 008_seed_dim_date.sql)
CREATE TABLE IF NOT EXISTS gold.dim_date (
    date_key        INT PRIMARY KEY,             -- YYYYMMDD integer key
    full_date       DATE NOT NULL UNIQUE,
    day             SMALLINT NOT NULL,
    month           SMALLINT NOT NULL,
    month_name      TEXT NOT NULL,
    quarter         SMALLINT NOT NULL,
    year            SMALLINT NOT NULL,
    day_of_week     SMALLINT NOT NULL,           -- 1=Sunday, 7=Saturday
    day_name        TEXT NOT NULL,
    is_weekend      BOOLEAN NOT NULL,
    is_holiday_br   BOOLEAN NOT NULL DEFAULT FALSE,
    week_of_year    SMALLINT NOT NULL
);
COMMENT ON TABLE gold.dim_date IS 'Calendar dimension. Pre-seeded 2024-2030. is_holiday_br manually maintained.';

-- DIM: Customer dimension
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.dim_customer AS
SELECT
    c.id                                                            AS customer_key,
    c.email,
    c.full_name,
    c.city,
    c.state,
    c.acquisition_source,
    COALESCE(
        CASE
            WHEN SUM(o.total_brl) FILTER (WHERE o.status = 'paid') >= 2000 THEN 'VIP'
            WHEN SUM(o.total_brl) FILTER (WHERE o.status = 'paid') >= 500  THEN 'regular'
            WHEN MAX(o.created_at) < NOW() - INTERVAL '90 days'            THEN 'churned'
            ELSE 'new'
        END, 'new'
    )                                                               AS segment,
    MIN(o.created_at) FILTER (WHERE o.status = 'paid')             AS first_order_date,
    COUNT(o.id) FILTER (WHERE o.status = 'paid')                   AS lifetime_orders,
    COALESCE(SUM(o.total_brl) FILTER (WHERE o.status = 'paid'), 0) AS ltv_brl,
    c.created_at
FROM silver.customers c
LEFT JOIN silver.orders o ON o.customer_id = c.id
GROUP BY c.id, c.email, c.full_name, c.city, c.state, c.acquisition_source, c.created_at;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_customer_key ON gold.dim_customer(customer_key);
COMMENT ON MATERIALIZED VIEW gold.dim_customer IS 'Customer dimension with LTV, segment, first order date. Refreshed daily.';

-- DIM: Product dimension
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.dim_product AS
SELECT
    p.id            AS product_key,
    p.sku,
    p.name,
    p.flavor,
    p.price_brl,
    CASE
        WHEN p.price_brl >= 200 THEN 'premium'
        WHEN p.price_brl >= 100 THEN 'mid'
        ELSE 'entry'
    END             AS price_tier,
    p.active,
    p.created_at
FROM silver.products p;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_product_key ON gold.dim_product(product_key);
COMMENT ON MATERIALIZED VIEW gold.dim_product IS 'Product dimension with price tier. Refreshed daily.';

-- DIM: Channel dimension (derived from UTM)
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.dim_channel AS
SELECT DISTINCT
    MD5(COALESCE(utm_source,'(none)') || COALESCE(utm_medium,'(none)') || COALESCE(utm_campaign,'(none)'))::UUID AS channel_key,
    COALESCE(utm_source, '(none)')                  AS utm_source,
    COALESCE(utm_medium, '(none)')                  AS utm_medium,
    COALESCE(utm_campaign, '(none)')                AS utm_campaign,
    COALESCE(channel_group, 'direct')               AS channel_group
FROM silver.utm_sessions;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_channel_key ON gold.dim_channel(channel_key);
COMMENT ON MATERIALIZED VIEW gold.dim_channel IS 'Channel attribution dimension from UTM sessions. Refreshed daily.';

-- DIM: Subscription dimension
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.dim_subscription AS
SELECT
    s.id                                                                AS subscription_key,
    s.customer_id,
    s.product_id,
    s.frequency,
    s.status,
    s.cohort_month,
    EXTRACT(MONTH FROM AGE(NOW(), s.created_at))::INT                   AS months_active,
    s.created_at
FROM silver.subscriptions s;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_subscription_key ON gold.dim_subscription(subscription_key);
COMMENT ON MATERIALIZED VIEW gold.dim_subscription IS 'Subscription dimension with cohort and months active. Refreshed daily.';

-- FACT: Orders (main revenue fact)
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_orders AS
SELECT
    oi.id                                                               AS fact_order_item_id,
    o.id                                                                AS order_id,
    o.customer_id                                                       AS customer_key,
    oi.product_id                                                       AS product_key,
    TO_CHAR(o.created_at AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::INT AS date_key,
    MD5(
        COALESCE(us.utm_source,'(none)') ||
        COALESCE(us.utm_medium,'(none)') ||
        COALESCE(us.utm_campaign,'(none)')
    )::UUID                                                             AS channel_key,
    o.subscription_id                                                   AS subscription_key,
    oi.qty,
    oi.unit_price,
    oi.qty * oi.unit_price                                              AS gross_revenue_brl,
    ROUND((o.discount_brl / NULLIF(o.total_brl + o.discount_brl, 0)) * oi.qty * oi.unit_price, 2) AS discount_allocated_brl,
    oi.qty * oi.unit_price - ROUND((o.discount_brl / NULLIF(o.total_brl + o.discount_brl, 0)) * oi.qty * oi.unit_price, 2) AS net_revenue_brl,
    o.status,
    o.is_first_order,
    o.subscription_id IS NOT NULL                                       AS is_subscription_order,
    o.created_at
FROM silver.order_items oi
JOIN silver.orders o ON o.id = oi.order_id
LEFT JOIN silver.utm_sessions us ON us.session_id = o.session_id;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_orders_id ON gold.fact_orders(fact_order_item_id);
CREATE INDEX IF NOT EXISTS idx_fact_orders_date ON gold.fact_orders(date_key);
CREATE INDEX IF NOT EXISTS idx_fact_orders_customer ON gold.fact_orders(customer_key);
COMMENT ON MATERIALIZED VIEW gold.fact_orders IS 'Order fact. Grain: one row per order line item. Net revenue after discount allocation.';

-- FACT: Funnel events
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_funnel_events AS
SELECT
    rs.id                                                               AS event_id,
    rs.session_id,
    us.id                                                               AS channel_key,
    TO_CHAR(rs.occurred_at AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::INT AS date_key,
    rs.event_type,
    rs.occurred_at
FROM bronze.raw_sessions rs
LEFT JOIN silver.utm_sessions us ON us.session_id = rs.session_id;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_funnel_id ON gold.fact_funnel_events(event_id);
CREATE INDEX IF NOT EXISTS idx_fact_funnel_date ON gold.fact_funnel_events(date_key);
COMMENT ON MATERIALIZED VIEW gold.fact_funnel_events IS 'Funnel event fact. Grain: one row per session event. Source: bronze.raw_sessions.';
```

---

### migrations/006_gold_full.sql
```sql
-- AM Gummies: Gold layer — Full Product additions (Phase 4-5)
-- Run after 004_silver_full.sql and 005_gold_mvp.sql

-- FACT: Email performance per sequence step
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_email_performance AS
SELECT
    ess.id                                          AS sequence_step_key,
    es.name                                         AS sequence_name,
    es.trigger                                      AS sequence_trigger,
    ess.order_index,
    ess.subject,
    COUNT(*) FILTER (WHERE ee.event_type = 'sent')      AS sent_count,
    COUNT(*) FILTER (WHERE ee.event_type = 'opened')    AS opened_count,
    COUNT(*) FILTER (WHERE ee.event_type = 'clicked')   AS clicked_count,
    COUNT(*) FILTER (WHERE ee.event_type = 'unsubscribed') AS unsub_count,
    ROUND(
        COUNT(*) FILTER (WHERE ee.event_type = 'opened')::NUMERIC /
        NULLIF(COUNT(*) FILTER (WHERE ee.event_type = 'sent'), 0) * 100, 2
    )                                               AS open_rate_pct,
    ROUND(
        COUNT(*) FILTER (WHERE ee.event_type = 'clicked')::NUMERIC /
        NULLIF(COUNT(*) FILTER (WHERE ee.event_type = 'sent'), 0) * 100, 2
    )                                               AS ctr_pct
FROM silver.email_sequence_steps ess
JOIN silver.email_sequences es ON es.id = ess.sequence_id
LEFT JOIN silver.email_events ee ON ee.sequence_step_id = ess.id
GROUP BY ess.id, es.name, es.trigger, ess.order_index, ess.subject;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_email_perf_key ON gold.fact_email_performance(sequence_step_key);
COMMENT ON MATERIALIZED VIEW gold.fact_email_performance IS '[FULL] Email performance by sequence step: open rate, CTR.';

-- FACT: AI recommendation performance
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_ai_performance AS
SELECT
    ar.id                                           AS recommendation_id,
    ar.customer_id                                  AS customer_key,
    ar.recommended_product_id                       AS product_key,
    TO_CHAR(ar.generated_at AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::INT AS date_key,
    ar.confidence_score,
    ar.accepted,
    ar.resulting_order_id IS NOT NULL               AS converted,
    COALESCE(o.total_brl, 0)                        AS revenue_attributed_brl,
    ar.generated_at
FROM silver.ai_recommendations ar
LEFT JOIN silver.orders o ON o.id = ar.resulting_order_id;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_ai_perf_id ON gold.fact_ai_performance(recommendation_id);
COMMENT ON MATERIALIZED VIEW gold.fact_ai_performance IS '[FULL] AI recommendation outcomes: acceptance rate, revenue attributed.';

-- DIM: Customer health profile
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.dim_health_profile AS
SELECT
    chp.customer_id                                 AS customer_key,
    chp.age_range,
    chp.activity_level,
    ARRAY_TO_STRING(chp.goals, ', ')                AS goals_csv,
    ARRAY_TO_STRING(chp.dietary_restrictions, ', ') AS restrictions_csv,
    CARDINALITY(chp.goals)                          AS goals_count,
    chp.created_at
FROM silver.customer_health_profiles chp;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_health_profile_key ON gold.dim_health_profile(customer_key);
COMMENT ON MATERIALIZED VIEW gold.dim_health_profile IS '[FULL] Customer health profile dimension for AI segmentation.';

-- FACT: Loyalty summary
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_loyalty AS
SELECT
    lp.customer_id                                  AS customer_key,
    lp.balance                                      AS current_balance,
    lp.lifetime_earned,
    lp.lifetime_redeemed,
    COUNT(lt.id) FILTER (WHERE lt.type = 'earned')  AS earn_events,
    COUNT(lt.id) FILTER (WHERE lt.type = 'redeemed') AS redeem_events,
    lp.updated_at
FROM silver.loyalty_points lp
LEFT JOIN silver.loyalty_transactions lt ON lt.customer_id = lp.customer_id
GROUP BY lp.customer_id, lp.balance, lp.lifetime_earned, lp.lifetime_redeemed, lp.updated_at;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_loyalty_key ON gold.fact_loyalty(customer_key);
COMMENT ON MATERIALIZED VIEW gold.fact_loyalty IS '[FULL] Loyalty points summary per customer.';
```

---

### migrations/007_rls.sql
```sql
-- AM Gummies: Row Level Security policies
-- Enable RLS on all silver tables that customers access directly.
-- Bronze and Gold are accessed server-side only (service_role key).

-- Enable RLS
ALTER TABLE silver.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.abandoned_carts ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.loyalty_points ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.loyalty_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.ai_recommendations ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.ai_chat_sessions ENABLE ROW LEVEL SECURITY;

-- Policies: customer sees only their own data
-- Uses auth.uid() from Supabase Auth (assumes customers.id = auth.uid())

CREATE POLICY "customer_own_data" ON silver.customers
    FOR ALL USING (auth.uid() = id);

CREATE POLICY "customer_own_orders" ON silver.orders
    FOR ALL USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_order_items" ON silver.order_items
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM silver.orders o WHERE o.id = order_id AND o.customer_id = auth.uid())
    );

CREATE POLICY "customer_own_subscriptions" ON silver.subscriptions
    FOR ALL USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_carts" ON silver.abandoned_carts
    FOR ALL USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_reviews" ON silver.reviews
    FOR ALL USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_loyalty" ON silver.loyalty_points
    FOR SELECT USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_loyalty_tx" ON silver.loyalty_transactions
    FOR SELECT USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_ai_recs" ON silver.ai_recommendations
    FOR SELECT USING (auth.uid() = customer_id);

CREATE POLICY "customer_own_ai_sessions" ON silver.ai_chat_sessions
    FOR ALL USING (auth.uid() = customer_id);

-- Public read: products and reviews (approved only)
ALTER TABLE silver.products ENABLE ROW LEVEL SECURITY;
CREATE POLICY "public_read_products" ON silver.products FOR SELECT USING (active = TRUE);

ALTER TABLE silver.reviews ENABLE ROW LEVEL SECURITY;
CREATE POLICY "public_read_approved_reviews" ON silver.reviews FOR SELECT USING (approved = TRUE);
```

---

### migrations/008_seed_dim_date.sql
```sql
-- AM Gummies: Seed gold.dim_date for 2024-2030
-- Run once after 005_gold_mvp.sql

INSERT INTO gold.dim_date (
    date_key, full_date, day, month, month_name, quarter, year,
    day_of_week, day_name, is_weekend, week_of_year
)
SELECT
    TO_CHAR(d, 'YYYYMMDD')::INT                                     AS date_key,
    d::DATE                                                          AS full_date,
    EXTRACT(DAY FROM d)::SMALLINT                                    AS day,
    EXTRACT(MONTH FROM d)::SMALLINT                                  AS month,
    TO_CHAR(d, 'Month')                                              AS month_name,
    EXTRACT(QUARTER FROM d)::SMALLINT                                AS quarter,
    EXTRACT(YEAR FROM d)::SMALLINT                                   AS year,
    EXTRACT(DOW FROM d)::SMALLINT + 1                                AS day_of_week,
    TO_CHAR(d, 'Day')                                                AS day_name,
    EXTRACT(DOW FROM d) IN (0, 6)                                    AS is_weekend,
    EXTRACT(WEEK FROM d)::SMALLINT                                   AS week_of_year
FROM GENERATE_SERIES('2024-01-01'::DATE, '2030-12-31'::DATE, '1 day'::INTERVAL) d
ON CONFLICT (date_key) DO NOTHING;

-- Mark Brazilian national holidays 2025 (update annually)
UPDATE gold.dim_date SET is_holiday_br = TRUE WHERE full_date IN (
    '2025-01-01', -- Ano Novo
    '2025-03-03', -- Carnaval
    '2025-03-04', -- Carnaval
    '2025-04-18', -- Sexta-feira Santa
    '2025-04-21', -- Tiradentes
    '2025-05-01', -- Dia do Trabalho
    '2025-06-19', -- Corpus Christi
    '2025-09-07', -- Independência
    '2025-10-12', -- Nossa Senhora Aparecida
    '2025-11-02', -- Finados
    '2025-11-15', -- Proclamação da República
    '2025-11-20', -- Consciência Negra
    '2025-12-25'  -- Natal
);
```

---

## STEP 3 — Write catalog files

### catalog/bronze.md
Write a markdown table for each bronze table with columns: Column | Type | Description | Nullable | Source.
Include table-level metadata: Owner, Layer, Refresh, SLA.
Tables to document: raw_orders, raw_sessions, raw_email_events, raw_payment_events, raw_whatsapp_events, raw_ai_interactions.

### catalog/silver.md
Same format. Document all silver tables: leads, customers, products, discount_codes, subscriptions, orders, order_items, abandoned_carts, reviews, utm_sessions, email_sequences, email_sequence_steps, email_events, customer_health_profiles, ai_recommendations, ai_chat_sessions, loyalty_points, loyalty_transactions, referrals, bundles, stock_alerts.

### catalog/gold.md
Document all Gold materialized views. For each: description, grain (what one row represents), source tables, key columns, refresh schedule.
Views: dim_date, dim_customer, dim_product, dim_channel, dim_subscription, fact_orders, fact_funnel_events, fact_email_performance, fact_ai_performance, dim_health_profile, fact_loyalty.

### catalog/metrics.md
Define each KPI with: Name | Formula | Source View | Available From Phase.
Metrics: MRR, ARR, LTV, CAC, Churn Rate, Cart Recovery Rate, Funnel Conversion Rate, AI Acceptance Rate, Revenue per AI Recommendation, NPS Proxy.

---

## STEP 4 — Write lineage/lineage.md

Document full data lineage as a markdown table with columns:
Target Table | Source Table(s) | Transform Type | Logic Summary | Trigger

Use this data:

| Target | Source(s) | Transform | Logic | Trigger |
|--------|-----------|-----------|-------|---------|
| silver.orders | bronze.raw_orders | Clean + type | Parse payload jsonb, validate status, set is_first_order via trigger | Edge Function on payment webhook |
| silver.email_events | bronze.raw_email_events | Deduplicate + enrich | Match provider_event_id, resolve customer_id from email | Edge Function on email provider webhook |
| silver.utm_sessions | bronze.raw_sessions | Aggregate | First event per session_id, derive channel_group | Edge Function on session start |
| silver.abandoned_carts | bronze.raw_sessions | Detect + flag | session with add_cart but no purchase after 30min | Cron Edge Function every 30min |
| gold.dim_customer | silver.customers + silver.orders | Aggregate | LTV sum, segment CASE, first_order_date | REFRESH MATERIALIZED VIEW daily 06:00 BRT |
| gold.fact_orders | silver.order_items + silver.orders + silver.utm_sessions | Join + calculate | net_revenue = gross - discount_allocated, channel_key from MD5 | REFRESH MATERIALIZED VIEW daily 06:00 BRT |
| gold.fact_funnel_events | bronze.raw_sessions + silver.utm_sessions | Join | All raw session events enriched with channel | REFRESH MATERIALIZED VIEW daily 06:00 BRT |
| gold.dim_subscription | silver.subscriptions | Compute | months_active = EXTRACT MONTH FROM AGE | REFRESH MATERIALIZED VIEW daily 06:00 BRT |
| gold.fact_ai_performance | silver.ai_recommendations + silver.orders | Join | revenue_attributed from resulting_order_id | REFRESH MATERIALIZED VIEW daily 06:00 BRT |

---

## STEP 5 — Write README.md

Include:
- Project overview (AM Gummies, DB Owner: Artur Leao de Menezes Lobao)
- Architecture diagram in ASCII showing Bronze → Silver → Gold → BI
- Migration execution order with one-line description per file
- How to connect Power BI / Tableau (host: Supabase project URL, port 5432, database postgres, schema: gold)
- How to refresh Gold layer manually: `SELECT refresh_gold_views();`
- Link to /catalog/ for full data dictionary

---

## VALIDATION CHECKLIST
After creating all files, verify:
- [ ] All 8 migration files exist in /migrations/
- [ ] All 4 catalog files exist in /catalog/
- [ ] lineage/lineage.md exists
- [ ] README.md exists
- [ ] SQL files have no syntax errors (check for unclosed parentheses, missing semicolons)
- [ ] All foreign key references point to existing tables (in order: schemas → bronze → silver_mvp → silver_full → gold_mvp → gold_full → rls → seed)
- [ ] Every table has a COMMENT
- [ ] Every materialized view has a UNIQUE INDEX

## NOTES FOR CLAUDE CODE
- Do not ask for Supabase credentials. Generate all SQL files locally.
- The SQL is ready to copy-paste into Supabase SQL Editor or run via `supabase db push`.
- If pgvector extension is not available in the Supabase project, comment out the `embedding vector(1536)` column in silver.customer_health_profiles and add a TODO comment.
- Run migrations strictly in numbered order. Each file depends on the previous.
- Phase tags: [MVP] = run migrations 001-005 + 007 + 008. [FULL] = also run 004 + 006.
