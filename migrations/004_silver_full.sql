-- AM Gummies: Silver layer — Full Product tables (Phase 4-5)
-- Run after 003_silver_mvp.sql

-- FIX: pgvector extension required for embedding column below.
-- If not available in your Supabase plan, comment out the embedding column and the CREATE EXTENSION line.
CREATE EXTENSION IF NOT EXISTS vector;

-- [FULL] Customer health profile (onboarding survey)
CREATE TABLE IF NOT EXISTS silver.customer_health_profiles (
    id                      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id             UUID UNIQUE NOT NULL REFERENCES silver.customers(id),
    goals                   TEXT[],              -- ['energy','focus','immunity','weight_management']
    dietary_restrictions    TEXT[],              -- ['vegan','gluten_free','no_soy']
    age_range               TEXT,                -- '18-25','26-35','36-45','46-55','55+'
    activity_level          TEXT CHECK (activity_level IN ('sedentary','light','moderate','active','athlete')),
    onboarding_answers      JSONB,               -- full survey payload
    -- TODO: comment out the line below if pgvector extension is not enabled in your Supabase project
    embedding               vector(1536),        -- pgvector: customer profile embedding for AI similarity search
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
        balance           = silver.loyalty_points.balance + NEW.points_delta,
        lifetime_earned   = silver.loyalty_points.lifetime_earned + CASE WHEN NEW.points_delta > 0 THEN NEW.points_delta ELSE 0 END,
        lifetime_redeemed = silver.loyalty_points.lifetime_redeemed + CASE WHEN NEW.points_delta < 0 THEN ABS(NEW.points_delta) ELSE 0 END,
        updated_at        = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_update_loyalty_balance ON silver.loyalty_transactions;
CREATE TRIGGER trg_update_loyalty_balance
    AFTER INSERT ON silver.loyalty_transactions
    FOR EACH ROW EXECUTE FUNCTION silver.update_loyalty_balance();

-- Trigger: auto-update updated_at for FULL tables
DROP TRIGGER IF EXISTS trg_health_profiles_updated_at ON silver.customer_health_profiles;
CREATE TRIGGER trg_health_profiles_updated_at
    BEFORE UPDATE ON silver.customer_health_profiles
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

DROP TRIGGER IF EXISTS trg_ai_chat_sessions_updated_at ON silver.ai_chat_sessions;
CREATE TRIGGER trg_ai_chat_sessions_updated_at
    BEFORE UPDATE ON silver.ai_chat_sessions
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

-- Indexes
CREATE INDEX IF NOT EXISTS idx_ai_recommendations_customer ON silver.ai_recommendations(customer_id);
CREATE INDEX IF NOT EXISTS idx_loyalty_transactions_customer ON silver.loyalty_transactions(customer_id);
CREATE INDEX IF NOT EXISTS idx_referrals_referrer ON silver.referrals(referrer_customer_id);
CREATE INDEX IF NOT EXISTS idx_health_profiles_customer ON silver.customer_health_profiles(customer_id);
-- pgvector index for similarity search (cosine distance)
CREATE INDEX IF NOT EXISTS idx_health_profiles_embedding ON silver.customer_health_profiles
    USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);
