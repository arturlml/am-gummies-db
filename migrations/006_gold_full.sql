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
    COUNT(*) FILTER (WHERE ee.event_type = 'sent')        AS sent_count,
    COUNT(*) FILTER (WHERE ee.event_type = 'opened')      AS opened_count,
    COUNT(*) FILTER (WHERE ee.event_type = 'clicked')     AS clicked_count,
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

-- Utility: replace refresh_gold_views() to include all Gold views (MVP + FULL)
-- Replaces the MVP version created in 005_gold_mvp.sql.
CREATE OR REPLACE FUNCTION refresh_gold_views()
RETURNS TEXT AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_customer;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_product;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_channel;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_subscription;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_orders;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_funnel_events;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_email_performance;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_ai_performance;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.dim_health_profile;
    REFRESH MATERIALIZED VIEW CONCURRENTLY gold.fact_loyalty;
    RETURN 'All Gold views (MVP + FULL) refreshed at ' || NOW()::TEXT;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
COMMENT ON FUNCTION refresh_gold_views() IS 'Refreshes all Gold materialized views (MVP + FULL). Run daily at 06:00 BRT.';
