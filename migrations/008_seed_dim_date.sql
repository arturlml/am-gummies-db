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

-- Mark Brazilian national holidays 2026 (pre-populated)
UPDATE gold.dim_date SET is_holiday_br = TRUE WHERE full_date IN (
    '2026-01-01', -- Ano Novo
    '2026-02-16', -- Carnaval
    '2026-02-17', -- Carnaval
    '2026-04-03', -- Sexta-feira Santa
    '2026-04-21', -- Tiradentes
    '2026-05-01', -- Dia do Trabalho
    '2026-06-04', -- Corpus Christi
    '2026-09-07', -- Independência
    '2026-10-12', -- Nossa Senhora Aparecida
    '2026-11-02', -- Finados
    '2026-11-15', -- Proclamação da República
    '2026-11-20', -- Consciência Negra
    '2026-12-25'  -- Natal
);
