# Silver Layer — Data Catalog

**Layer:** Silver (Cleaned Operational Data)
**Owner:** Artur Leao de Menezes Lobao
**Refresh:** Real-time via application writes and Edge Functions
**SLA:** Consistent with bronze within 30 seconds (Edge Function processing time)
**Policy:** Cleaned, typed, deduplicated. Application reads and writes here. Source for Gold.

---

## silver.leads

**Description:** Email leads captured before purchase (e.g., newsletter, quiz, landing page opt-in).
**Grain:** One row per unique email address.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| email | TEXT | Lead email address — UNIQUE | No | Frontend |
| name | TEXT | Lead name (if captured) | Yes | Frontend |
| source | TEXT | Acquisition source: utm_source or 'organic' | Yes | URL param |
| created_at | TIMESTAMPTZ | When lead was captured | No | System |
| converted_at | TIMESTAMPTZ | When lead became a customer (set by Edge Function) | Yes | Edge Function |

---

## silver.customers

**Description:** Registered buyers who have completed at least one purchase.
**Grain:** One row per customer. CPF is unique when provided (allows guest checkout without CPF).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key (also used as Supabase Auth UID) | No | uuid_generate_v4() |
| email | TEXT | Customer email — UNIQUE | No | Checkout |
| full_name | TEXT | Full name as entered at checkout | No | Checkout |
| phone | TEXT | Phone number (WhatsApp preferred) | Yes | Checkout |
| cpf | TEXT | Brazilian CPF — UNIQUE when provided | Yes | Checkout |
| city | TEXT | Customer city | Yes | Checkout |
| state | CHAR(2) | Brazilian state code: SP, RJ, MG, etc. | Yes | Checkout |
| acquisition_source | TEXT | First utm_source (set once, never overwritten) | Yes | Edge Function |
| created_at | TIMESTAMPTZ | Account creation timestamp | No | System |
| updated_at | TIMESTAMPTZ | Last update — maintained by trigger | No | Trigger |

---

## silver.products

**Description:** Product catalog. One row per SKU. Includes stock level and active flag.
**Grain:** One row per SKU.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| name | TEXT | Product display name | No | Admin |
| sku | TEXT | Unique stock-keeping unit code — UNIQUE | No | Admin |
| flavor | TEXT | Flavor variant (e.g., 'Maracujá', 'Limão') | Yes | Admin |
| description | TEXT | Product description for PDP | Yes | Admin |
| price_brl | NUMERIC(10,2) | Current price in BRL | No | Admin |
| stock_qty | INT | Available stock quantity | No | Admin/Webhook |
| active | BOOLEAN | Whether product is visible on storefront | No | Admin |
| images | TEXT[] | Array of Supabase Storage URLs | Yes | Admin |
| created_at | TIMESTAMPTZ | Product creation timestamp | No | System |
| updated_at | TIMESTAMPTZ | Last update — maintained by trigger | No | Trigger |

---

## silver.discount_codes

**Description:** Promotional and cart recovery discount codes.
**Grain:** One row per discount code.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| code | TEXT | Discount code string — UNIQUE | No | Admin |
| type | TEXT | 'percent' or 'fixed' | No | Admin |
| value | NUMERIC(10,2) | Discount value: percentage (e.g. 10.00) or fixed BRL | No | Admin |
| max_uses | INT | Maximum allowed redemptions (null = unlimited) | Yes | Admin |
| uses_count | INT | Current redemption count | No | System |
| expires_at | TIMESTAMPTZ | Expiry datetime (null = never expires) | Yes | Admin |
| active | BOOLEAN | Whether code is currently valid | No | Admin |
| created_at | TIMESTAMPTZ | Code creation timestamp | No | System |

---

## silver.subscriptions

**Description:** Recurring subscription contracts between a customer and a product.
**Grain:** One row per subscription. A customer may have multiple subscriptions (different products).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | No | Checkout |
| product_id | UUID | FK → silver.products.id | No | Checkout |
| frequency | TEXT | 'monthly','bimonthly','quarterly' | No | Customer choice |
| status | TEXT | 'active','paused','cancelled' | No | System |
| discount_code_id | UUID | FK → silver.discount_codes.id (if applied) | Yes | Checkout |
| next_billing_date | DATE | Next scheduled charge date | No | Billing system |
| cohort_month | CHAR(7) | 'YYYY-MM' of first subscription — set by trigger | Yes | Trigger |
| created_at | TIMESTAMPTZ | Subscription start timestamp | No | System |
| updated_at | TIMESTAMPTZ | Last update — maintained by trigger | No | Trigger |

---

## silver.orders

**Description:** Purchase records for all completed and in-progress orders.
**Grain:** One row per order. is_first_order is set automatically by trigger.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | No | Checkout |
| subscription_id | UUID | FK → silver.subscriptions.id (null for one-off orders) | Yes | System |
| discount_code_id | UUID | FK → silver.discount_codes.id | Yes | Checkout |
| total_brl | NUMERIC(10,2) | Final order total after discounts | No | Checkout |
| discount_brl | NUMERIC(10,2) | Total discount amount applied | No | Checkout |
| status | TEXT | 'pending','paid','shipped','delivered','refunded','cancelled' | No | System/Webhook |
| payment_method | TEXT | 'credit_card','pix','boleto' | Yes | Gateway |
| payment_id | TEXT | Gateway transaction reference (links to bronze.raw_payment_events) | Yes | Gateway |
| is_first_order | BOOLEAN | True if this is the customer's first paid order — set by trigger | No | Trigger |
| session_id | TEXT | Browser session ID (links to bronze.raw_sessions) | Yes | Frontend |
| created_at | TIMESTAMPTZ | Order creation timestamp | No | System |
| updated_at | TIMESTAMPTZ | Last update — maintained by trigger | No | Trigger |

---

## silver.order_items

**Description:** Line items within each order — one row per product per order.
**Grain:** One row per product per order.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| order_id | UUID | FK → silver.orders.id | No | Checkout |
| product_id | UUID | FK → silver.products.id | No | Checkout |
| qty | INT | Quantity ordered | No | Checkout |
| unit_price | NUMERIC(10,2) | Price per unit at time of purchase (snapshot) | No | Checkout |
| created_at | TIMESTAMPTZ | Line item creation timestamp | No | System |

---

## silver.abandoned_carts

**Description:** Carts where the customer added items but did not complete checkout. Email is captured at checkout step 1 for recovery flows.
**Grain:** One row per abandoned session.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| session_id | TEXT | Browser session ID | No | Frontend |
| customer_id | UUID | FK → silver.customers.id (null if not logged in) | Yes | Frontend |
| email | TEXT | Email captured at checkout step 1 | Yes | Checkout |
| items | JSONB | Cart contents: [{product_id, qty, unit_price}] | No | Frontend |
| total_brl | NUMERIC(10,2) | Cart total at time of abandonment | Yes | Frontend |
| abandoned_at | TIMESTAMPTZ | When the cart was flagged as abandoned | No | Edge Function |
| recovery_email_sent_at | TIMESTAMPTZ | When recovery email was triggered | Yes | Email Edge Function |
| recovered_at | TIMESTAMPTZ | When customer completed purchase | Yes | Edge Function |
| recovered_order_id | UUID | FK → silver.orders.id of the recovery order | Yes | Edge Function |

---

## silver.reviews

**Description:** Customer product reviews with moderation. Only approved reviews are visible publicly (enforced by RLS).
**Grain:** One row per customer-product combination (a customer can review a product once).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | No | App |
| product_id | UUID | FK → silver.products.id | No | App |
| rating | SMALLINT | Star rating 1–5 | No | Customer |
| body | TEXT | Review text | Yes | Customer |
| approved | BOOLEAN | Admin moderation flag. False = not shown publicly | No | Admin |
| created_at | TIMESTAMPTZ | Review submission timestamp | No | System |

---

## silver.utm_sessions

**Description:** UTM attribution data per browser session. One row per unique session. channel_group is derived automatically.
**Grain:** One row per session_id.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| session_id | TEXT | Browser session ID — UNIQUE | No | Frontend |
| utm_source | TEXT | UTM source (e.g., 'google', 'instagram', 'email') | Yes | URL param |
| utm_medium | TEXT | UTM medium (e.g., 'cpc', 'email', 'organic') | Yes | URL param |
| utm_campaign | TEXT | UTM campaign name | Yes | URL param |
| utm_content | TEXT | UTM content (ad variant identifier) | Yes | URL param |
| utm_term | TEXT | UTM search keyword | Yes | URL param |
| landing_page | TEXT | First URL visited in the session | Yes | Frontend |
| channel_group | TEXT | Derived: 'paid','organic','email','whatsapp','direct' | Yes | Edge Function |
| created_at | TIMESTAMPTZ | Session start timestamp | No | System |
| converted_order_id | UUID | FK → silver.orders.id (set when session results in order) | Yes | Edge Function |

---

## silver.email_sequences

**Description:** CRM email automation sequence definitions. Each sequence has a trigger type and contains multiple steps.
**Grain:** One row per sequence.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| name | TEXT | Sequence display name (e.g., 'Cart Recovery 3-Email') | No | Admin |
| trigger | TEXT | 'abandoned_cart','post_purchase','win_back','onboarding','re_engagement' | No | Admin |
| active | BOOLEAN | Whether sequence is enabled | No | Admin |
| created_at | TIMESTAMPTZ | Creation timestamp | No | System |

---

## silver.email_sequence_steps

**Description:** Individual emails within a sequence, with ordering and delay configuration.
**Grain:** One row per step per sequence.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| sequence_id | UUID | FK → silver.email_sequences.id | No | Admin |
| order_index | SMALLINT | Execution order within sequence: 1, 2, 3... | No | Admin |
| delay_hours | INT | Hours to wait after previous step before sending | No | Admin |
| subject | TEXT | Email subject line | No | Admin |
| body_html | TEXT | Email body HTML content | No | Admin |
| created_at | TIMESTAMPTZ | Creation timestamp | No | System |

---

## silver.email_events

**Description:** Email events per customer/lead, linked to the specific sequence step that triggered them. Sourced from bronze.raw_email_events.
**Grain:** One row per email event per recipient.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id (null if recipient is a lead) | Yes | Edge Function |
| lead_id | UUID | FK → silver.leads.id (null if recipient is a customer) | Yes | Edge Function |
| sequence_step_id | UUID | FK → silver.email_sequence_steps.id | Yes | Edge Function |
| event_type | TEXT | 'sent','opened','clicked','unsubscribed','bounced' | No | Edge Function |
| occurred_at | TIMESTAMPTZ | When event occurred | No | Email provider |
| ingested_at | TIMESTAMPTZ | When row was inserted | No | System |

---

## silver.customer_health_profiles

**Description:** [FULL — Phase 4] Customer health data collected via onboarding survey. Includes pgvector embedding for AI similarity search.
**Grain:** One row per customer (UNIQUE on customer_id).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id — UNIQUE | No | Onboarding survey |
| goals | TEXT[] | Health goals: ['energy','focus','immunity','weight_management'] | Yes | Survey |
| dietary_restrictions | TEXT[] | Restrictions: ['vegan','gluten_free','no_soy'] | Yes | Survey |
| age_range | TEXT | Age bracket: '18-25','26-35','36-45','46-55','55+' | Yes | Survey |
| activity_level | TEXT | 'sedentary','light','moderate','active','athlete' | Yes | Survey |
| onboarding_answers | JSONB | Full survey payload for future re-processing | Yes | Survey |
| embedding | vector(1536) | pgvector profile embedding for similarity search | Yes | Anthropic API |
| created_at | TIMESTAMPTZ | Profile creation timestamp | No | System |
| updated_at | TIMESTAMPTZ | Last update — maintained by trigger | No | Trigger |

---

## silver.ai_recommendations

**Description:** [FULL — Phase 5] AI-generated product recommendations per customer. accepted column tracks whether recommendation converted.
**Grain:** One row per recommendation event.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | No | App |
| recommended_product_id | UUID | FK → silver.products.id | No | Claude API |
| reasoning_text | TEXT | Human-readable recommendation explanation | Yes | Claude API |
| confidence_score | NUMERIC(4,3) | Confidence 0.000–1.000 | Yes | Claude API |
| generated_at | TIMESTAMPTZ | When recommendation was generated | No | System |
| accepted | BOOLEAN | null=pending, true=purchased, false=dismissed | Yes | App |
| resulting_order_id | UUID | FK → silver.orders.id (set if recommendation converted) | Yes | Edge Function |

---

## silver.ai_chat_sessions

**Description:** [FULL — Phase 5] Full AI conversation history per customer session. messages array is append-only.
**Grain:** One row per chat session.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | Yes | App |
| session_type | TEXT | 'onboarding','recommendation','support','general' | Yes | App |
| messages | JSONB | Message array: [{role, content, timestamp}] | No | App |
| total_tokens | INT | Cumulative tokens for this session | Yes | Anthropic API |
| created_at | TIMESTAMPTZ | Session start | No | System |
| updated_at | TIMESTAMPTZ | Last message added — maintained by trigger | No | Trigger |

---

## silver.loyalty_points

**Description:** [FULL — Phase 4] Current loyalty points balance per customer. Updated automatically by trigger on loyalty_transactions insert.
**Grain:** One row per customer (UNIQUE on customer_id).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id — UNIQUE | No | Trigger |
| balance | INT | Current spendable balance | No | Trigger |
| lifetime_earned | INT | Total points ever earned | No | Trigger |
| lifetime_redeemed | INT | Total points ever redeemed | No | Trigger |
| updated_at | TIMESTAMPTZ | Last balance change | No | Trigger |

---

## silver.loyalty_transactions

**Description:** [FULL — Phase 4] Individual point earn/redeem events. Triggers an update to loyalty_points balance on each insert.
**Grain:** One row per transaction.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| customer_id | UUID | FK → silver.customers.id | No | App |
| order_id | UUID | FK → silver.orders.id (if triggered by purchase) | Yes | App |
| type | TEXT | 'earned','redeemed','expired','bonus' | No | App |
| points_delta | INT | Points change: positive=earn, negative=redeem | No | App |
| description | TEXT | Human-readable reason (e.g., 'Order #123 purchase') | Yes | App |
| occurred_at | TIMESTAMPTZ | When transaction occurred | No | System |

---

## silver.referrals

**Description:** [FULL — Phase 4] Referral program tracking. Links referrer to referred customer and tracks reward issuance.
**Grain:** One row per referral invitation.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| referrer_customer_id | UUID | FK → silver.customers.id (who referred) | No | App |
| referred_email | TEXT | Email of the person invited | No | App |
| referred_customer_id | UUID | FK → silver.customers.id (set when referred person purchases) | Yes | Edge Function |
| converted_at | TIMESTAMPTZ | When referred person made first purchase | Yes | Edge Function |
| reward_issued | BOOLEAN | Whether referrer received their reward | No | App |
| reward_order_id | UUID | FK → silver.orders.id (discount/reward order) | Yes | App |
| created_at | TIMESTAMPTZ | Referral creation timestamp | No | System |

---

## silver.bundles

**Description:** [FULL — Phase 4] Product bundle definitions. A bundle groups multiple products with a combined discount.
**Grain:** One row per bundle definition.

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| name | TEXT | Bundle display name | No | Admin |
| product_ids | UUID[] | Array of silver.products.id included in bundle | No | Admin |
| discount_pct | NUMERIC(5,2) | Bundle discount percentage (e.g. 10.00 = 10%) | No | Admin |
| active | BOOLEAN | Whether bundle is currently available | No | Admin |
| created_at | TIMESTAMPTZ | Bundle creation timestamp | No | System |

---

## silver.stock_alerts

**Description:** [FULL — Phase 4] Stock level alert events. Triggered when product stock crosses thresholds.
**Grain:** One row per alert event (multiple alerts possible per product over time).

| Column | Type | Description | Nullable | Source |
|--------|------|-------------|----------|--------|
| id | UUID | Primary key | No | uuid_generate_v4() |
| product_id | UUID | FK → silver.products.id | No | Trigger/Webhook |
| alert_type | TEXT | 'low_stock','out_of_stock','restock' | No | System |
| qty_at_alert | INT | Stock quantity when alert was triggered | No | System |
| threshold | INT | Stock quantity threshold that triggered alert | Yes | Config |
| resolved | BOOLEAN | Whether alert has been actioned | No | Admin |
| occurred_at | TIMESTAMPTZ | When alert was triggered | No | System |
