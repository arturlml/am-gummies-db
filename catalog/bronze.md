# Bronze Layer — Data Catalog

**Layer:** Bronze (Raw Ingestion)
**Owner:** Artur Leao de Menezes Lobao
**Refresh:** Append-only via Edge Functions (real-time on webhook trigger)
**SLA:** All raw events persisted within 5 seconds of receipt
**Policy:** Never update or delete rows. Bronze is the source of truth for replay.

---

## bronze.raw_orders

**Description:** Raw order events received from checkout frontend and subscription renewal system.
**Source:** Checkout frontend → Supabase Edge Function → bronze.raw_orders
**Refresh:** Real-time (webhook on checkout completion)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| session_id | TEXT | Browser session identifier linking to raw_sessions | No | Frontend |
| source | TEXT | Event origin: 'checkout', 'subscription_renewal', etc. | Yes | Frontend/API |
| payload | JSONB | Full raw payload as received (order details, customer info) | No | Frontend/API |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |

---

## bronze.raw_sessions

**Description:** Raw web funnel events tracked per browser session. Every pageview, cart action, and checkout step is captured here.
**Source:** Frontend JS tracker → Supabase Edge Function → bronze.raw_sessions
**Refresh:** Real-time (one insert per user event)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| session_id | TEXT | Browser session ID (same across all events in one visit) | No | Frontend |
| event_type | TEXT | 'pageview','add_cart','checkout_start','purchase','abandon' | No | Frontend |
| page_url | TEXT | Full URL where the event occurred | Yes | Frontend |
| utm_source | TEXT | UTM source parameter (e.g., 'google', 'instagram') | Yes | URL param |
| utm_medium | TEXT | UTM medium (e.g., 'cpc', 'email') | Yes | URL param |
| utm_campaign | TEXT | UTM campaign name | Yes | URL param |
| utm_content | TEXT | UTM content (ad creative identifier) | Yes | URL param |
| utm_term | TEXT | UTM search term | Yes | URL param |
| referrer | TEXT | HTTP Referrer header | Yes | Browser |
| payload | JSONB | Additional event properties (product_id, cart_value, etc.) | Yes | Frontend |
| occurred_at | TIMESTAMPTZ | UTC timestamp when event happened in browser | No | Frontend |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |

---

## bronze.raw_email_events

**Description:** Raw email events received via webhook from email provider (Klaviyo or Brevo). One row per event.
**Source:** Email provider → webhook → Supabase Edge Function → bronze.raw_email_events
**Refresh:** Real-time (webhook on each email event)
**Dedup key:** provider_event_id (UNIQUE constraint)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| provider_event_id | TEXT | Unique event ID from provider — deduplication key | No | Email provider |
| event_type | TEXT | 'sent','opened','clicked','unsubscribed','bounced' | No | Email provider |
| email | TEXT | Recipient email address | No | Email provider |
| sequence_step_id | TEXT | Provider-side step identifier (resolved to UUID in silver) | Yes | Email provider |
| payload | JSONB | Full webhook payload from provider | Yes | Email provider |
| occurred_at | TIMESTAMPTZ | UTC timestamp when event occurred at provider | No | Email provider |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |

---

## bronze.raw_payment_events

**Description:** Raw payment gateway webhook events (Stripe or Pagar.me). Every status change generates a new row.
**Source:** Payment gateway → webhook → Supabase Edge Function → bronze.raw_payment_events
**Refresh:** Real-time (webhook on payment state change)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| payment_id | TEXT | Gateway transaction ID | No | Gateway |
| status | TEXT | 'pending','paid','failed','refunded','disputed' | No | Gateway |
| amount_brl | NUMERIC(10,2) | Transaction amount in Brazilian Reais | No | Gateway |
| customer_email | TEXT | Customer email from gateway (may differ from silver.customers) | Yes | Gateway |
| payload | JSONB | Full raw gateway payload | No | Gateway |
| occurred_at | TIMESTAMPTZ | UTC timestamp when event occurred at gateway | No | Gateway |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |

---

## bronze.raw_whatsapp_events

**Description:** [FULL — Phase 4] Raw WhatsApp messages via Z-API. Captures both inbound customer messages and outbound bot/agent messages.
**Source:** Z-API webhook → Supabase Edge Function → bronze.raw_whatsapp_events
**Refresh:** Real-time (webhook on each message)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| phone | TEXT | Customer WhatsApp phone number (E.164 format) | No | Z-API |
| direction | TEXT | 'inbound' (customer→bot) or 'outbound' (bot→customer) | No | Z-API |
| message_body | TEXT | Plain text content of the message | Yes | Z-API |
| payload | JSONB | Full Z-API webhook payload (media, metadata, etc.) | Yes | Z-API |
| occurred_at | TIMESTAMPTZ | UTC timestamp when message was sent/received | No | Z-API |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |

---

## bronze.raw_ai_interactions

**Description:** [FULL — Phase 5] Raw AI model interaction events (Claude). Captures every API call for cost tracking, quality review, and model performance analysis.
**Source:** Application code → logged to bronze after each Anthropic API call
**Refresh:** Real-time (one row per API call)

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | BIGSERIAL | Auto-incremented primary key | No | System |
| customer_id | UUID | Customer UUID if user is authenticated (null for anonymous) | Yes | App |
| interaction_type | TEXT | 'recommendation','chat','onboarding' | No | App |
| model | TEXT | Anthropic model ID (e.g., 'claude-sonnet-4-20250514') | No | Anthropic API |
| prompt_tokens | INT | Number of input tokens consumed | Yes | Anthropic API |
| completion_tokens | INT | Number of output tokens generated | Yes | Anthropic API |
| prompt_summary | TEXT | Short summary of the prompt (not full text, for privacy) | Yes | App |
| response_summary | TEXT | Short summary of model response | Yes | App |
| payload | JSONB | Full API request/response metadata | Yes | Anthropic API |
| occurred_at | TIMESTAMPTZ | UTC timestamp when API call was made | No | App |
| ingested_at | TIMESTAMPTZ | UTC timestamp when row was inserted | No | System (NOW()) |
