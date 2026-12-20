-- PART 1 | DATA QUALITY CHECKS (Task 3)

-- 1. Row counts and date coverage
SELECT 'transactions' AS table_name, COUNT(*) AS row_count,
       MIN(transaction_date) AS first_date, MAX(transaction_date) AS last_date
FROM freshmart.fresh.transactions
UNION ALL
SELECT 'stores', COUNT(*), NULL, NULL FROM freshmart.fresh.stores
UNION ALL
SELECT 'stockouts', COUNT(*), MIN(date), MAX(date) FROM freshmart.fresh.stockouts;

-- 2. Duplicate and missing checks on transactions
SELECT
    COUNT(*)                                   AS total_rows,
    COUNT(DISTINCT transaction_id)             AS distinct_transaction_ids,
    SUM(CASE WHEN customer_id IS NULL THEN 1 ELSE 0 END)       AS blank_customer_id,
    SUM(CASE WHEN num_items <= 0 THEN 1 ELSE 0 END)            AS zero_or_negative_items,
    SUM(CASE WHEN basket_value_zar <= 0 THEN 1 ELSE 0 END)     AS zero_or_negative_value,
    MIN(basket_value_zar) AS min_value,
    MAX(basket_value_zar) AS max_value,
    MIN(num_items)        AS min_items,
    MAX(num_items)        AS max_items
FROM freshmart.fresh.transactions;

-- 3. Loyalty flag vs customer_id must agree
SELECT is_loyalty_member,
       COUNT(*) AS rows_in_group,
       SUM(CASE WHEN customer_id IS NULL THEN 1 ELSE 0 END) AS blank_customer_id
FROM freshmart.fresh.transactions
GROUP BY is_loyalty_member;

-- 4. Orphan check: transactions or stockouts with no matching store
SELECT COUNT(*) AS transactions_without_store
FROM freshmart.fresh.transactions t
LEFT JOIN freshmart.fresh.stores s ON t.store_id = s.store_id
WHERE s.store_id IS NULL;

SELECT COUNT(*) AS stockouts_without_store
FROM freshmart.fresh.stockouts o
LEFT JOIN freshmart.fresh.stores s ON o.store_id = s.store_id
WHERE s.store_id IS NULL;

-- 5. Store names are NOT unique (e.g. "FreshMart George 1" is two stores) -> always join on store_id
SELECT store_name, COUNT(*) AS stores_with_this_name
FROM freshmart.fresh.stores
GROUP BY store_name
HAVING COUNT(*) > 1;

-- 6. More than one stockout on the same store-day? (would duplicate transactions on join)
SELECT store_id, date, COUNT(*) AS events
FROM freshmart.fresh.stockouts
GROUP BY store_id, date
HAVING COUNT(*) > 1;

-- 7. Stockout profile: what, when, how long
SELECT category, note, COUNT(*) AS events, AVG(duration_hours) AS avg_hours
FROM freshmart.fresh.stockouts
GROUP BY category, note;


-- PART 2 | BUILD THE PROCESSED TABLE (Tasks 3 and 4)

CREATE OR REPLACE TEMP VIEW freshmart_processed AS
WITH stockout_by_store_day AS (
    -- one row per store-day, so the join below cannot duplicate transactions
    SELECT
        store_id,
        CAST(date AS DATE)  AS stockout_date,
        COUNT(*)            AS stockout_events,
        SUM(duration_hours) AS stockout_hours
    FROM freshmart.fresh.stockouts
    GROUP BY store_id, CAST(date AS DATE)
),

joined AS (
    -- join transactions to stores (every transaction has a store) and
    -- to stockouts (LEFT JOIN: most store-days have no stockout)
    SELECT
        t.transaction_id,
        t.store_id,
        s.store_name,
        s.province,
        s.store_format,
        s.floor_area_sqm,
        s.opened_year,
        s.region_manager,
        s.has_nearby_competitor,
        CAST(s.competitor_open_date AS DATE)    AS competitor_open_date,
        CAST(t.transaction_date AS DATE)        AS transaction_date,
        t.day_of_week,
        t.customer_id,
        t.is_loyalty_member,
        t.num_items,
        t.basket_value_zar,
        t.payment_method,
        o.stockout_events,
        o.stockout_hours
    FROM freshmart.fresh.transactions t
    INNER JOIN freshmart.fresh.stores s
        ON t.store_id = s.store_id
    LEFT JOIN stockout_by_store_day o
        ON t.store_id = o.store_id
       AND CAST(t.transaction_date AS DATE) = o.stockout_date
),

derived AS (
    -- simple derived fields: time, weekday type, loyalty label, price per item
    SELECT
        *,
        MONTH(transaction_date) AS month_num,
        CASE MONTH(transaction_date)
            WHEN 1  THEN '01 Jan' WHEN 2  THEN '02 Feb' WHEN 3  THEN '03 Mar'
            WHEN 4  THEN '04 Apr' WHEN 5  THEN '05 May' WHEN 6  THEN '06 Jun'
            WHEN 7  THEN '07 Jul' WHEN 8  THEN '08 Aug' WHEN 9  THEN '09 Sep'
            WHEN 10 THEN '10 Oct' WHEN 11 THEN '11 Nov' ELSE '12 Dec'
        END AS month_label,
        CASE WHEN MONTH(transaction_date) <= 6 THEN 'H1 (Jan-Jun)'
             ELSE 'H2 (Jul-Dec)' END AS half_year,
        CASE WHEN MONTH(transaction_date) <= 3 THEN 'Q1'
             WHEN MONTH(transaction_date) <= 6 THEN 'Q2'
             WHEN MONTH(transaction_date) <= 9 THEN 'Q3'
             ELSE 'Q4' END AS quarter,
        CASE WHEN day_of_week IN ('Saturday', 'Sunday') THEN 'Weekend'
             ELSE 'Weekday' END AS day_type,
        CASE WHEN is_loyalty_member = 'Yes' THEN 'Loyalty member'
             ELSE 'Non-member' END AS loyalty_segment,
        ROUND(basket_value_zar / num_items, 2) AS avg_price_per_item,
        CASE WHEN stockout_events IS NULL THEN 'No stockout'
             ELSE 'Household Cleaning stockout' END AS stockout_flag
    FROM joined
),

bucketed AS (
    -- buckets: basket value, item count, trip type, competitor phase
    SELECT
        *,
        CASE WHEN basket_value_zar < 100 THEN '1) Under R100'
             WHEN basket_value_zar < 300 THEN '2) R100 - R299'
             WHEN basket_value_zar < 500 THEN '3) R300 - R499'
             ELSE '4) R500 and above' END AS basket_value_band,
        CASE WHEN num_items <= 5  THEN '1) 1-5 items'
             WHEN num_items <= 10 THEN '2) 6-10 items'
             WHEN num_items <= 20 THEN '3) 11-20 items'
             ELSE '4) 21+ items' END AS item_count_band,
        -- the item-count histogram has two humps with a valley at 8-10 items
        CASE WHEN num_items <= 8 THEN 'Top-up trip (1-8 items)'
             ELSE 'Main shop (9+ items)' END AS trip_type,
        -- competitor timing, store by store
        CASE WHEN has_nearby_competitor = 'No' THEN 'No competitor nearby'
             WHEN transaction_date < competitor_open_date THEN 'Competitor store - before opening'
             ELSE 'Competitor store - after opening' END AS competitor_phase,
        -- fixed calendar windows (used for a fair before/after comparison):
        -- first discounter opened 1 Aug, last one opened 15 Oct
        CASE WHEN transaction_date < CAST('2025-08-01' AS DATE) THEN '1) Jan-Jul (before any opening)'
             WHEN transaction_date < CAST('2025-10-16' AS DATE) THEN '2) 1 Aug-15 Oct (openings rolling out)'
             ELSE '3) 16 Oct-Dec (all openings done)' END AS competitor_window
    FROM derived
)

SELECT
    transaction_id, transaction_date, month_num, month_label, quarter, half_year,
    day_of_week, day_type,
    store_id, store_name, province, store_format, floor_area_sqm, opened_year, region_manager,
    has_nearby_competitor, competitor_open_date, competitor_phase, competitor_window,
    customer_id, is_loyalty_member, loyalty_segment, payment_method,
    num_items, basket_value_zar, avg_price_per_item,
    basket_value_band, item_count_band, trip_type,
    stockout_flag, stockout_events, stockout_hours
FROM bucketed
ORDER BY transaction_date, transaction_id;

-- PART 3 | BUSINESS-QUESTION QUERIES 
-- Run after Part 2. Each query (Q01 to Q16) answers one business question

-- Q01 | Is the decline real? Monthly trend of volume, basket value, items and revenue
WITH monthly AS (
    SELECT
        month_num, month_label,
        COUNT(*)                          AS transactions,
        SUM(basket_value_zar)             AS revenue_zar,
        AVG(basket_value_zar)             AS avg_basket_value_zar,
        AVG(num_items)                    AS avg_items_per_basket,
        SUM(CASE WHEN trip_type LIKE 'Top-up%' THEN 1 ELSE 0 END) AS topup_trips
    FROM freshmart_processed
    GROUP BY month_num, month_label
)
SELECT
    month_label, transactions, revenue_zar, avg_basket_value_zar, avg_items_per_basket,
    ROUND(100.0 * topup_trips / transactions, 1) AS topup_share_pct
FROM monthly
ORDER BY month_num;

-- Q02 | How big is the change? First half vs second half of the year
WITH halves AS (
    SELECT
        half_year,
        COUNT(*)              AS transactions,
        SUM(basket_value_zar) AS revenue_zar,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY half_year
)
SELECT * FROM halves ORDER BY half_year;

-- Q03 | Do loyalty members and non-members move the same way? (monthly)
WITH loyalty_monthly AS (
    SELECT
        month_num, month_label, loyalty_segment,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY month_num, month_label, loyalty_segment
)
SELECT * FROM loyalty_monthly ORDER BY month_num, loyalty_segment;

-- Q04 | Is the shape of the basket distribution changing? Basket value band by month
WITH band_counts AS (
    SELECT month_num, month_label, basket_value_band, COUNT(*) AS transactions
    FROM freshmart_processed
    GROUP BY month_num, month_label, basket_value_band
),
month_totals AS (
    SELECT month_num, COUNT(*) AS month_transactions
    FROM freshmart_processed
    GROUP BY month_num
)
SELECT
    b.month_label, b.basket_value_band, b.transactions,
    ROUND(100.0 * b.transactions / m.month_transactions, 1) AS share_of_month_pct
FROM band_counts b
INNER JOIN month_totals m ON b.month_num = m.month_num
ORDER BY b.month_num, b.basket_value_band;

-- Q05 | Mix shift or real behaviour change? Trip type share and value per trip, by month
WITH trip_monthly AS (
    SELECT
        month_num, month_label, trip_type,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY month_num, month_label, trip_type
),
month_totals AS (
    SELECT month_num, COUNT(*) AS month_transactions
    FROM freshmart_processed
    GROUP BY month_num
)
SELECT
    t.month_label, t.trip_type, t.transactions,
    ROUND(100.0 * t.transactions / m.month_transactions, 1) AS share_of_month_pct,
    t.avg_basket_value_zar, t.avg_items_per_basket
FROM trip_monthly t
INNER JOIN month_totals m ON t.month_num = m.month_num
ORDER BY t.month_num, t.trip_type;

-- Q06 | Mix vs rate by half-year and loyalty segment (feeds the decomposition)
WITH seg AS (
    SELECT
        half_year, loyalty_segment, trip_type,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar
    FROM freshmart_processed
    GROUP BY half_year, loyalty_segment, trip_type
)
SELECT * FROM seg ORDER BY loyalty_segment, half_year, trip_type;

-- Q07 | Competitor effect: before vs after the discounter opened (competitor stores only)
WITH phases AS (
    SELECT
        competitor_phase,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket,
        SUM(CASE WHEN trip_type LIKE 'Top-up%' THEN 1 ELSE 0 END) AS topup_trips
    FROM freshmart_processed
    GROUP BY competitor_phase
)
SELECT
    competitor_phase, transactions, avg_basket_value_zar, avg_items_per_basket,
    ROUND(100.0 * topup_trips / transactions, 1) AS topup_share_pct
FROM phases
ORDER BY competitor_phase;

-- Q08 | Fair test (difference-in-differences inputs): competitor vs no-competitor stores, by calendar window
WITH windows AS (
    SELECT
        has_nearby_competitor, competitor_window,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket,
        SUM(CASE WHEN trip_type LIKE 'Top-up%' THEN 1 ELSE 0 END) AS topup_trips
    FROM freshmart_processed
    GROUP BY has_nearby_competitor, competitor_window
)
SELECT
    has_nearby_competitor, competitor_window, transactions,
    avg_basket_value_zar, avg_items_per_basket,
    ROUND(100.0 * topup_trips / transactions, 1) AS topup_share_pct
FROM windows
ORDER BY has_nearby_competitor, competitor_window;

-- Q09 | Competitor vs non-competitor stores, month by month
WITH grp_monthly AS (
    SELECT
        month_num, month_label, has_nearby_competitor,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY month_num, month_label, has_nearby_competitor
)
SELECT * FROM grp_monthly ORDER BY month_num, has_nearby_competitor;

-- Q10 | Does store format change the picture? (H1 vs H2)
WITH fmt AS (
    SELECT
        store_format, half_year,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY store_format, half_year
)
SELECT * FROM fmt ORDER BY store_format, half_year;

-- Q11 | Does province change the picture? (H1 vs H2)
WITH prov AS (
    SELECT
        province, half_year,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar,
        AVG(num_items)        AS avg_items_per_basket
    FROM freshmart_processed
    GROUP BY province, half_year
)
SELECT * FROM prov ORDER BY province, half_year;

-- Q12 | Stockouts: weekend baskets at the 6 affected stores, 6 Sep - 20 Dec 2025,
--       stockout days vs weekend days with no stockout (same stores, same period)
WITH affected_stores AS (
    SELECT DISTINCT store_id FROM freshmart.fresh.stockouts
),
weekend_sample AS (
    SELECT p.*
    FROM freshmart_processed p
    INNER JOIN affected_stores a ON p.store_id = a.store_id
    WHERE p.day_type = 'Weekend'
      AND p.transaction_date >= CAST('2025-09-06' AS DATE)
      AND p.transaction_date <= CAST('2025-12-20' AS DATE)
)
SELECT
    stockout_flag,
    COUNT(*)              AS transactions,
    AVG(basket_value_zar) AS avg_basket_value_zar,
    AVG(num_items)        AS avg_items_per_basket
FROM weekend_sample
GROUP BY stockout_flag
ORDER BY stockout_flag;

-- Q13 | Stockout effect store by store (same sample as Q12)
WITH affected_stores AS (
    SELECT DISTINCT store_id FROM freshmart.fresh.stockouts
),
weekend_sample AS (
    SELECT p.*
    FROM freshmart_processed p
    INNER JOIN affected_stores a ON p.store_id = a.store_id
    WHERE p.day_type = 'Weekend'
      AND p.transaction_date >= CAST('2025-09-06' AS DATE)
      AND p.transaction_date <= CAST('2025-12-20' AS DATE)
)
SELECT
    store_id, store_name, store_format, stockout_flag,
    COUNT(*)              AS transactions,
    AVG(basket_value_zar) AS avg_basket_value_zar
FROM weekend_sample
GROUP BY store_id, store_name, store_format, stockout_flag
ORDER BY store_id, stockout_flag;

-- Q14 | Is day of week a red herring?
WITH dow AS (
    SELECT
        day_of_week, day_type, half_year,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar
    FROM freshmart_processed
    GROUP BY day_of_week, day_type, half_year
)
SELECT * FROM dow ORDER BY day_of_week, half_year;

-- Q15 | Is payment method a red herring?
WITH pay AS (
    SELECT
        payment_method, half_year,
        COUNT(*)              AS transactions,
        AVG(basket_value_zar) AS avg_basket_value_zar
    FROM freshmart_processed
    GROUP BY payment_method, half_year
)
SELECT * FROM pay ORDER BY payment_method, half_year;

-- Q16 | Store scorecard: H1 vs H2 basket value for every store (42 rows)
WITH store_half AS (
    SELECT
        store_id,
        AVG(CASE WHEN half_year LIKE 'H1%' THEN basket_value_zar END) AS h1_avg_basket,
        AVG(CASE WHEN half_year LIKE 'H2%' THEN basket_value_zar END) AS h2_avg_basket,
        SUM(CASE WHEN half_year LIKE 'H1%' THEN 1 ELSE 0 END)         AS h1_transactions,
        SUM(CASE WHEN half_year LIKE 'H2%' THEN 1 ELSE 0 END)         AS h2_transactions
    FROM freshmart_processed
    GROUP BY store_id
),
store_stockouts AS (
    SELECT store_id, COUNT(*) AS stockout_events
    FROM freshmart.fresh.stockouts
    GROUP BY store_id
)
SELECT
    s.store_id, s.store_name, s.province, s.store_format, s.has_nearby_competitor,
    s.competitor_open_date,
    h.h1_transactions, h.h2_transactions, h.h1_avg_basket, h.h2_avg_basket,
    ROUND(100.0 * (h.h2_avg_basket - h.h1_avg_basket) / h.h1_avg_basket, 1) AS basket_change_pct,
    COALESCE(o.stockout_events, 0) AS stockout_events
FROM freshmart.fresh.stores s
INNER JOIN store_half h ON s.store_id = h.store_id
LEFT JOIN store_stockouts o ON s.store_id = o.store_id
ORDER BY basket_change_pct;
