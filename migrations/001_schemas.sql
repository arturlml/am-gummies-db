-- AM Gummies: Create schemas
-- Run first. All other migrations depend on this.

CREATE SCHEMA IF NOT EXISTS bronze;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;

COMMENT ON SCHEMA bronze IS 'Raw ingestion layer. Append-only. No transformations. Source of truth.';
COMMENT ON SCHEMA silver IS 'Cleaned, typed, deduplicated operational data. OLTP core.';
COMMENT ON SCHEMA gold IS 'Star schema analytical layer. Materialized views. Consumed by Power BI / Tableau.';
