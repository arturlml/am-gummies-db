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

-- Trigger: auto-update updated_at timestamps
CREATE OR REPLACE FUNCTION silver.touch_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_customers_updated_at ON silver.customers;
CREATE TRIGGER trg_customers_updated_at
    BEFORE UPDATE ON silver.customers
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

DROP TRIGGER IF EXISTS trg_products_updated_at ON silver.products;
CREATE TRIGGER trg_products_updated_at
    BEFORE UPDATE ON silver.products
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

DROP TRIGGER IF EXISTS trg_orders_updated_at ON silver.orders;
CREATE TRIGGER trg_orders_updated_at
    BEFORE UPDATE ON silver.orders
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

DROP TRIGGER IF EXISTS trg_subscriptions_updated_at ON silver.subscriptions;
CREATE TRIGGER trg_subscriptions_updated_at
    BEFORE UPDATE ON silver.subscriptions
    FOR EACH ROW EXECUTE FUNCTION silver.touch_updated_at();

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
