-- AM Gummies: Row Level Security policies
-- Enable RLS on all silver tables that customers access directly.
-- Bronze and Gold are accessed server-side only (service_role key).
--
-- IMPORTANT: This file contains both MVP and FULL sections.
-- MVP section: tables from 003_silver_mvp.sql — safe to run without 004.
-- FULL section: wrapped in DO blocks that check table existence, so this file
-- is safe to run in MVP-only mode (skipping 004_silver_full.sql).

-- ============================================================
-- MVP TABLES
-- ============================================================

ALTER TABLE silver.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.abandoned_carts ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE silver.products ENABLE ROW LEVEL SECURITY;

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

-- Public read policies (no auth required)
CREATE POLICY "public_read_products" ON silver.products
    FOR SELECT USING (active = TRUE);

CREATE POLICY "public_read_approved_reviews" ON silver.reviews
    FOR SELECT USING (approved = TRUE);

-- ============================================================
-- FULL TABLES (safe in MVP-only mode — checks table existence)
-- ============================================================

DO $$
BEGIN
    IF EXISTS (SELECT FROM pg_tables WHERE schemaname = 'silver' AND tablename = 'loyalty_points') THEN
        EXECUTE 'ALTER TABLE silver.loyalty_points ENABLE ROW LEVEL SECURITY';
        EXECUTE 'CREATE POLICY "customer_own_loyalty" ON silver.loyalty_points FOR SELECT USING (auth.uid() = customer_id)';
    END IF;

    IF EXISTS (SELECT FROM pg_tables WHERE schemaname = 'silver' AND tablename = 'loyalty_transactions') THEN
        EXECUTE 'ALTER TABLE silver.loyalty_transactions ENABLE ROW LEVEL SECURITY';
        EXECUTE 'CREATE POLICY "customer_own_loyalty_tx" ON silver.loyalty_transactions FOR SELECT USING (auth.uid() = customer_id)';
    END IF;

    IF EXISTS (SELECT FROM pg_tables WHERE schemaname = 'silver' AND tablename = 'ai_recommendations') THEN
        EXECUTE 'ALTER TABLE silver.ai_recommendations ENABLE ROW LEVEL SECURITY';
        EXECUTE 'CREATE POLICY "customer_own_ai_recs" ON silver.ai_recommendations FOR SELECT USING (auth.uid() = customer_id)';
    END IF;

    IF EXISTS (SELECT FROM pg_tables WHERE schemaname = 'silver' AND tablename = 'ai_chat_sessions') THEN
        EXECUTE 'ALTER TABLE silver.ai_chat_sessions ENABLE ROW LEVEL SECURITY';
        EXECUTE 'CREATE POLICY "customer_own_ai_sessions" ON silver.ai_chat_sessions FOR ALL USING (auth.uid() = customer_id)';
    END IF;
END $$;
