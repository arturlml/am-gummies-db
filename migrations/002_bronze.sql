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
    sequence_step_id    TEXT,                    -- provider-side step ID (UUID resolved in silver)
    payload             JSONB,
    occurred_at         TIMESTAMPTZ NOT NULL,
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
COMMENT ON TABLE bronze.raw_email_events IS 'Raw email events from provider webhook. Append-only. sequence_step_id is provider string, resolved to UUID in silver.';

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
