# FreshMart Supermarkets: Why Is Our Basket Getting Smaller?

A business analysis of declining transaction value across a national grocery chain

**Author:** Lukhanyo Vunjana

## The business problem

FreshMart operates 42 stores across Gauteng, Western Cape and KwaZulu-Natal in three formats (Large, Medium, Express). The Head of Retail Operations reported:

> "Footfall is up, but our sales aren't growing. It feels like people are buying less per visit."

The goal was to turn that hunch into a measurable problem, find where and why basket value is falling, and recommend actions leadership can test.

## Headline answer

Footfall is up and revenue is down because shoppers are making **more small top-up trips and fewer main shops**. A discounter opening nearby made this much worse in 12 stores, and weekend stockouts hurt 6 stores.

| Metric | Result |
|---|---|
| Transactions, H2 vs H1 | +6.8% |
| Revenue, H2 vs H1 | -3.9% |
| Average basket value, H2 vs H1 | -10.0% (R290 to R261) |
| Average basket value, Dec vs Jan | -17% |
| Top-up trips (1-8 items), share of all trips | 35% in January to 50% in December |
| Value of a top-up trip / a main shop | About R90 / about R410, flat all year |
| Share of the H1 to H2 fall caused by trip mix | 91% (9% is value per trip) |
| Stores with a new discounter (12) vs the rest (30) | -23% vs -8% (about R42 per basket extra) |
| Basket on weekend stockout days | -15% (R232 vs R274), 6 stores only |

**Ruled out as causes:** price per item (flat at about R20.4 to R20.5), store format, province, day of week and payment method.

## Dataset

A representative extract of FreshMart's 2025 data, provided as three linked tables that join on `store_id`:

| Table | Grain | Rows |
|---|---|---|
| Transactions | One row per basket | 64,330 |
| Stores | One row per store | 42 |
| Stockouts | One row per stockout event | 119 |

The data is a sample, so it is used to compare and find patterns, not to report total turnover. Customer IDs appear about once each (1.02 transactions per ID), so repeat-visit frequency cannot be measured.

## Approach

1. **Define and scope.** Basket size is measured as rand value per till transaction, with item count as a cross-check. The change is quantified as H1 vs H2 and January vs December.
2. **Hypotheses.** Behaviour shift, competition, availability (stockouts), pricing, store format, province, day of week, payment method and loyalty.
3. **Data quality.** Profiled row counts, date coverage, duplicates, blanks, orphan keys and loyalty-flag consistency. Found that six store names are shared by two stores each, so every join and group uses `store_id`.
4. **Transform in SQL.** Joined the three tables and built buckets: month and half-year, weekday/weekend, loyalty segment, basket value band, item-count band, trip type (top-up vs main shop), competitor phase and stockout flag.
5. **Analyse and segment.** Monthly trends, trip mix and a mix-vs-rate decomposition, a difference-in-differences comparison of competitor and non-competitor stores, and a stockout comparison at the affected stores.
6. **Recommend and measure.** Prioritised actions, owners, risks, success metrics and a control-vs-treatment pilot design.

## Recommendations

1. **Stock-up rewards:** bonus loyalty points above a basket threshold and multi-buy bundles, to win back main shops.
2. **Defend the 12 discounter stores:** local price match on key lines and stock-up offers.
3. **Fix weekend replenishment:** Friday delivery cut-off and safety stock for Household Cleaning at the 6 affected stores.
4. **Lift top-up baskets:** a convenience attach range and express tills.

**How to test:** treat 6 of the 12 competitor stores, keep 6 matched stores as control (same format and province), run for 8 weeks and compare the change in each group. Track average basket value, top-up share, the competitor-store gap versus control and weekend stockout days.

## Tools

- **SQL** (Databricks-compatible, simple CTEs, joins, CASE buckets and GROUP BY; no advanced SQL)
- **Excel** (formula-driven pivot-style tables and native charts)
- **PowerPoint** (12-slide executive deck)
- **Dashboards** (interactive HTML page plus Power BI-style, Databricks-style and Looker Studio-style PDF layouts)
