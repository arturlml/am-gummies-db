-- AM Gummies: Gold layer — MVP materialized views (Star Schema)
-- Consumed by Power BI / Tableau via direct PostgreSQL connector.
-- IMPORTANT: Always use MATERIALIZED VIEW, not plain VIEW. Power BI/Tableau perform better on physical tables.
-- Refresh: run SELECT refresh_gold_views(); daily at 06:00 BRT.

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
-- FIX: channel_key now uses same MD5(utm_source||medium||campaign) formula as dim_channel
-- so BI tools can join fact_funnel_events → dim_channel correctly.
CREATE MATERIALIZED VIEW IF NOT EXISTS gold.fact_funnel_events AS
SELECT
    rs.id                                                               AS event_id,
    rs.session_id,
    MD5(
        COALESCE(rs.utm_source,'(none)') ||
        COALESCE(rs.utm_medium,'(none)') ||
        COALESCE(rs.utm_campaign,'(none)')
    )::UUID                                                             AS channel_key,
    TO_CHAR(rs.occurred_at AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::INT AS date_key,
    rs.event_type,
    rs.occurred_at
FROM bronze.raw_sessions rs;

CREATE UNIQUE INDEX IF NOT EXISTS idx_fact_funnel_id ON gold.fact_funnel_events(event_id);
CREATE INDEX IF NOT EXISTS idx_fact_funnel_date ON gold.fact_funnel_events(date_key);
COMMENT ON MATERIALIZED VIEW gold.fact_funnel_events IS 'Funnel event fact. Grain: one row per session event. channel_key joins to gold.dim_channel.';

-- Utility: refresh all Gold MVP materialized views
-- Call daily at 06:00 BRT via Supabase cron or pg_cron extension.
-- FULL version in 006_gold_full.sql replaces this function to include all views.
CREATE OR REPLACE FUNCTION refresh_gold_views()
RETURNS TEXT AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_customer;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_product;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_channel;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_subscription;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_orders;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_funnel_events;
    RETURN 'Gold MVP views refreshed at ' || NOW()::TEXT;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
COMMENT ON FUNCTION refresh_gold_views() IS 'Refreshes all Gold materialized views. Run daily at 06:00 BRT.';
