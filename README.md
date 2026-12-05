# Olist E-commerce Data Warehouse Using Medallion Architecture (SQL Server)

> An end-to-end data warehouse project in T-SQL that simulates building an ETL data pipeline, utilising the Medallion Architecture to move date through Bronze, Silver and Gold layers to delive a star schema ready for analysis. Every cleaning decision is driven by a quality check, verified by re-running that check, and documented. 

**This is Part 1 of 2.** Part 2 will use the Gold layer for analysis.

![Olist Star Schema](images/Olist_Data_Model.drawio.png)


---

# Business Problem

I imagine myself as a data engineer at an online marketplace that connects small sellers with customers across Brazil. The business collects its data in three separate operational systems, and analysts cannot trust the numbers coming out of them:

- The same review appears under several orders.
- City names for the same zip code are spelled differently across tables.
- Some orders have delivery dates that are earlier than their purchase date.
- Some orders have no items or no payments, and nobody knows whether that is normal.

Analysts and managers need to answer business questions, but before any of them can be answered reliably, the data needs a clean, documented and tested foundation. This project builds that foundation in three steps:

1. Load the raw data from three source systems into a **Bronze** layer, unchanged.
2. Clean, standardise, flag and enrich it in a **Silver** layer, recording every decision and the evidence behind it.
3. Model it as a **Gold** star schema that analysts can query directly, with quality checks at each layer.

Because bad rows are not always bad for every purpose (an order with a wrong delivery date still has valid revenue), the project **flags problem records with calculated columns instead of deleting them**, so that each analysis can decide what to exclude.

---

# Dataset

This project uses the **Brazilian E-Commerce Public Dataset by Olist** from [Kaggle](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce): real (anonymised) marketplace orders placed in Brazil between **2016 and 2018**. 

The nine CSV files are simulated to be grouped by a source system as they would come from in a real company, and the table prefixes (`ecom_`, `pim_`, `slm_`) carry that grouping through every layer:

![Integration Model Olist](images/data_integration_model.drawio.png)

| Source system | Prefix | File | Rows | Content |
|---------------|--------|------|-----:|---------|
| E-commerce Marketplace Platform | `ecom_` | `olist_customers_dataset.csv` | 99,441 | Customers (one `customer_id` per order; `customer_unique_id` identifies the person) |
| | | `olist_orders_dataset.csv` | 99,441 | Orders, status and timestamps |
| | | `olist_order_items_dataset.csv` | 112,650 | Items in each order, price and freight |
| | | `olist_order_payments_dataset.csv` | 103,886 | Payments for each order |
| | | `olist_order_reviews_dataset.csv` | 99,224 | Customer reviews |
| Product Information Management Platform | `pim_` | `olist_products_dataset.csv` | 32,951 | Product attributes |
| | | `product_category_name_translation.csv` | 71 | Portuguese to English category names |
| Seller & Logistics Management Platform | `slm_` | `olist_geolocation_dataset.csv` | 1,000,163 | Zip code prefixes with coordinates |
| | | `olist_sellers_dataset.csv` | 3,095 | Sellers and their locations |


The files are in the `dataset/` folder, split by source system.

---

# Project Workflow

```text
9 CSV files (3 source systems)
      ↓  BULK INSERT
Bronze Layer  - raw copy, no changes
      ↓  silver.load_silver
Silver Layer  - clean, standardise, flag and enrich
      ↓  Silver quality checks (tests/quality_checks_silver.sql)
Gold Layer    - star schema: 6 dimensions + 4 facts
      ↓  Gold quality checks (tests/quality_checks_gold.sql)
Part 2        - analysis and deliverable (planned)
```

Every layer is rebuilt by re-running its script: tables are truncated or dropped before loading, so the pipeline can be repeated without duplicating data.

---

## The check → transform → re-check loop

The Silver layer was built in a deliberate order rather than by guessing what needed cleaning:

1. **Check on Bronze.** Run the quality checks against the raw tables to measure what is actually wrong.
2. **Transform.** For each finding, decide whether to *fix* it (evidence supports a correction), *flag* it (cannot be corrected, but should be excluded from some analyses), *keep* it (it is a valid pattern) or *investigate* it. Then write the transformation.
3. **Re-check on Silver.** Point the same check queries at the Silver tables (changing the schema name from `bronze` to `silver`) and run them again. This proves that fixed issues are gone and that flagged issues are labelled.

![Flowchart](images/mermaid_flowchart.png)


# Architecture

---
## Bronze Layer: (Raw Data)

**Why:** Keep an untouched copy of the source so that any later cleaning decision can be traced and reversed.

**What I did:** Created one table per CSV (`scripts/bronze/ddl_bronze.sql`) and loaded them with `BULK INSERT` in a stored procedure, `bronze.load_bronze`. The procedure truncates each table first, prints the stage and duration of every load, and uses `TRY...CATCH` to report errors.

**Result:** 9 Bronze tables that mirror the 9 source files.
---

## Silver Layer: (Check -> Transform -> Re-check)

**Why:** The raw data contains duplicates, inconsistent labels, impossible dates and missing values. Each issue needed to be understood and a decision documented before the data could be modelled.

**What I did:** Wrote a stored procedure, `silver.load_silver`, that loads the nine tables in dependency order (for example, geolocation is loaded before customers and sellers, because they read from it). Every block starts with a header that states the table's grain, which of nine data-quality aspects were applied, and why. The nine aspects are:

1. NULL handling
2. Duplicate handling
3. Erroneous data
4. Data types and formats
5. Date and timestamp validation
6. Referential integrity
7. Business-rule validation
8. Standardisation and consistency
9. Data integration and enrichment

Columns that start with `c_` are **calculated flags** created in Silver (not source data). Silver tables also carry a `dwh_create_date` audit column.

## Summary results of Silver Transformation

| Table | Issue found | Decision |
|-------|-------------|----------|
| `slm_geolocation` | Many rows per zip code (different coordinates) | Reduced to one row per zip using `ROW_NUMBER()` |
| | Some customer and seller zips do not exist in the reference table | Appended them with NULL latitude and longitude (genuinely unknown). `c_geo_source` marks each row as `Reference` or `Derived` |
| `ecom_customers` | City differs from the reference table for the same zip (special characters, incomplete names) | Replaced with the reference city |
| `slm_sellers` | Same city and state mismatches | Replaced with the reference city and state |
| `pim_products` | 611 products have NULLs: 609 missing descriptive attributes, 1 missing physical dimensions, 1 missing everything | Genuinely missing, so kept and not imputed. `c_metadata_status` labels the pattern |
| `pim_product_category_name_translation` | Categories used by products that have no English translation | Appended so every product category exists in the lookup table |
| `ecom_orders` | NULL timestamps are normal for orders that have not reached a stage yet, but wrong for others | Validated against the expected order life cycle (see below) |
| `ecom_order_items` | Straight copy | Repeated products in one order are valid quantities, not duplicates |
| `ecom_order_payments` | `payment_installments = 0` is impossible | Set to 1 (documented assumption: paid in one go) |
| `ecom_order_reviews` | The same `review_id` appears under several orders; empty strings stored as comments | Kept all rows and flagged the review tied to the most recent purchase as `Primary review`. Empty strings converted to NULL |

Note: The next few sections are where I go into detail what I actually done for each table in Silver Transformation. Skip to ## Gold Layer: Star Schema to progress onwards.

### 1. Geolocation (`slm_geolocation`)

**Check on Bronze:** Bronze holds 1,000,163 rows, with many rows per zip code prefix (each with slightly different coordinates). Some zip codes that customers and sellers use do not exist in the reference table at all.

| Duplicate zipcodes |
|:--------------------:|
![Geolocation duplicate zipcodes](images/silver_a1_before.png) 

| Duplicate cities | Duplicate states |
|:--------------------:|:---------------------------:|
| ![Geolocation duplicate cities](images/silver_a4_before.png) | ![Geolocation duplicate states](images/silver_a5_before.png) |


**Transformation:**
- Reduced to **one row per zip code** by ranking rows with `ROW_NUMBER()` and keeping the most frequent combination.
- **Appended** customer and seller zip codes missing from the reference table, with NULL latitude and longitude (genuinely unknown, not "not applicable").
- Added `c_geo_source`: `Reference` (from the geolocation file) or `Derived` (added from customers or sellers).
- Trimmed city and state text.

**Re-check on Silver:** The zip code is now a unique key (A1), each zip has exactly one city and one state (A4, A5), and every customer and seller zip exists in the reference table (B5, C3). Every row with NULL coordinates is labelled `Derived` (gold checks B2, C2).

| Geolocation Silver Transformation |
|:---------------------------------:|
![Geolocation Silver Transformation](images/silver_geolocation_transformation.png)


### 2. Customers and Sellers (`ecom_customers`, `slm_sellers`)

**Check on Bronze:** Two kinds of disagreement with the reference geolocation table:
1. Some customers and sellers' zipcodes are not in the reference geolocation table.
2. Some customers have a *different zip code but the same city* as the reference.
3. Some have a *different zip code and a different city*, and some city names still did not match.

Investigating the mismatches showed they came from **special characters** and **incomplete names**, so the reference spelling is the correct one.

| Customers' city do not match reference table | Customers' state do not match reference table |
|:--------------------:|:---------------------------:|
| ![Customers unmatched city](images/silver_b6_before.png) | ![Customer unmatched state](images/silver_b7_before.png) |

| Sellers' city do not match reference table | Sellers' state do not match reference table |
|:--------------------:|:---------------------------:|
| ![Sellers unmatched city](images/silver_c4_before.png) | ![Sellers unmatched state](images/silver_c5_before.png) |


**Transformation:** Replaced the customer city (and, for sellers, the city and state) with the reference value. The missing zip codes were handled by the geolocation step above. `customer_unique_id` repeats by design (a person can place many orders), so those rows were **kept**: 2,997 customers appear more than once.

**Re-check on Silver:** City matches the reference for every customer and seller (B6, C4), state matches (B7, C5), and every row has a parent zip code (B5, C3).

| Customer Silver Transformation | 
|:--------------------:|
| ![Customer silver transformation](images/silver_customer_transformation.png) |

| Seller Silver Transformation |
|:---------------------------:|
| ![Seller Silver transformation](images/silver_seller_transformation.png) |

### 3. Products and Category Translation (`pim_products`, `pim_product_category_name_translation`)

**Check on Bronze:** 611 products contain NULLs, in three clear patterns:

| Pattern | Products |
|---------|---------:|
| Descriptive attributes missing, physical dimensions present | 609 |
| Physical dimensions missing, descriptive attributes present | 1 |
| Everything missing | 1 |

Separately, 2 product categories used by products had no English translation.

| NULLS in product descriptions |
|:-----------------------------:|
| ![NUllS in product description part 1](images/silver_d2_part1_before.png) ![NUllS in product description part 2](images/silver_d2_part2_before.png) ![NUllS in product description part 3](images/silver_d2_part3_before.png) | 

| Product categories (besides NULL) that dont have english translation |
|:--------------------------:|
|  ![Product cat no eng translate](images/silver_d4_before.png) |

**Transformation:**
- The NULLs are *genuinely missing* (every real product has a weight and a name), but there is no evidence for a replacement value, so they were **kept and not imputed**. `c_metadata_status` labels which pattern each product has.
- The 2 categories without a translation were **appended** to the translation table so every product category exists in the lookup.

**Re-check on Silver:** Every non-NULL product category now has a row in the translation table (D4). The only products left without a category are the 610 whose category is genuinely missing (609 + 1), which matches the NULL patterns above.

| Product Silver Transformation | 
|:--------------------:|
| ![Product Silver Transformation](images/silver_product_transformation.png) |

| Product Category English Translation Silver Transformation | 
|:--------------------:|
| ![Product Category English Translation Silver Transformation](images/silver_product_category_name_translation_transformation.png) |

### 4. Orders (`ecom_orders`)

**Check on Bronze:** Order dates contain NULLs and impossible sequences. To separate normal NULLs from errors, I defined the expected order life cycle, `created → approved → invoiced → processing → shipped → delivered`, with `canceled` and `unavailable` as exits, and the NULL pattern each status should have:

| Status | `approved_at` | `carrier_date` | `customer_date` |
|--------|:-:|:-:|:-:|
| created | NULL | NULL | NULL |
| approved / invoiced / processing | value | NULL | NULL |
| shipped | value | value | NULL |
| delivered | value | value | value |
| unavailable | value | NULL | NULL |
| canceled | one of three valid patterns (cancelled before approval, after approval, or after handover to the courier) | | |

So NULLs usually mean "not applicable yet", and only become errors when the status says a step has happened. Against these rules the checks found:

| Finding | Rows |
|---------|-----:|
| Delivered orders missing a timestamp (14 no approval, 2 no carrier date, 8 no delivery date) | 23 |
| Carrier received the order before it was purchased | 166 |
| Carrier received the order before it was approved | 1,359 |
| Delivered to the customer before approval | 61 |
| Delivered to the customer before reaching the carrier | 23 |
| Shipped order with no items | 1 |
| Delivered order with no payment | 1 |
| Customers with orders placed within seconds of each other | 763 |

Orders with no items are otherwise only canceled, unavailable, created or invoiced, which is a valid pattern.

**Transformation:** These problems **cannot be corrected** (there is no evidence for the true timestamp), and deleting the orders would remove valid revenue. So each order is **flagged** instead:

| Flag | What it checks |
|------|----------------|
| `c_delivery_timestamp_validity` | Delivered orders have all timestamps |
| `c_canceled_order_validity` | Canceled orders follow a valid NULL pattern |
| `c_date_order_validity` | Purchase ≤ approval ≤ carrier ≤ delivery |
| `c_order_item_validity` | Orders without items only have status canceled, unavailable, created or invoiced |
| `c_order_payment_validity` | Orders without payments only have status canceled, unavailable or created |
| `c_order_rapid_check` | `Rapid` if the same `customer_unique_id` placed another order fewer than 60 seconds apart |
| `c_overall_data_quality` | `Good` only if every flag above is clean, otherwise `Bad` |

**Re-check on Silver:** The invalid orders are still there, as they should be, but every one now carries an `Invalid` or `Rapid` flag. No order with a wrong status/NULL pattern is left unlabelled.

| Orders Silver Transformation | 
|:--------------------:|
| ![Orders Silver Transformation part1](images/silver_orders_part1_transformation.png) ![Orders Silver Transformation [art2]](images/silver_orders_part2_transformation.png)|

### 5. Order Items and Payments (`ecom_order_items`, `ecom_order_payments`)

**Check on Bronze:**
- *Items:* the composite key `(order_id, order_item_id)` is unique and items are numbered 1 to N within each order. The same product repeated in one order appears as separate item rows, which is a valid quantity pattern, not a duplicate.
- *Payments:* some rows have `payment_installments = 0`, which is impossible for a payment.


| Unique Composite keys in Items | Code Output | 
|:--------------------:|:--------------------:|
| ![Composite keys in order_it](images/silver_g6_code.png)| ![g6 output](images/silver_g6_output.png) | 

| Payment installemnts is 0 | 
|:--------------------:|
| ![Payment installemnts is 0](images/silver_h5_before.png)|


**Transformation:**
- Items were copied unchanged.
- Zero instalments were set to 1 (a documented assumption: the customer paid in one go). `payment_type` was trimmed.

**Re-check on Silver:** No payment has fewer than one instalment (H5, H6), and the item keys remain unique (G5, G6).


| Order Items Silver Transformation (no changes) | 
|:--------------------:|
| ![Order Items Silver Transformation (no changes)](images/silver_order_items_transformation.png)|

| Order Payments Silver Transformation | 
|:--------------------:|
| ![Order Payments Silver Transformation](images/silver_order_payments_transformation.png)|

### 6. Reviews (`ecom_order_reviews`)

**Check on Bronze:**
- **789** `review_id`s appear more than once, which accounts for 1,603 rows. Each `review_id` belongs to a single customer, but is attached to several of that customer's orders.
- 1,479 of the rows with a duplicated `review_id` belong to rapid orders, and 124 to non-rapid orders. The rapid ones are very likely one purchase that the system split into several orders. The non-rapid ones are likely system errors.
- 10 identical review records exist under different `review_id`s, but they have no title or comment, so it is a coincidence between different customers, not an error.
- 11 rows store an empty string instead of NULL for the title or message.

| Duplicate review_ids | Proportion of duplicate review_ids |
|:--------------------:|:--------------------:|
| ![Duplicate review_ids](images/silver_i2_before.png)| ![Proportion of duplicate review_ids](images/silver_i11.png) | 

| Duplicate exact records due to coincidence | 
|:--------------------:|
| ![Duplicate exact records due to sheer coincidence](images/silver_i10.png)|

| NULL in title or message | 
|:--------------------:|
| ![NULL in title or message](images/silver_i5_before.png)|

**Transformation:**
- Kept every row and added `c_is_primary_review`: the review tied to the customer's **most recent purchase** is `Primary review`, and the others are `Secondary review`.
- Converted empty comments to NULL using `NULLIF(TRIM(...), '')`.

**Re-check on Silver:** Check I2 still reports the 789 repeated `review_id`s, **by design**, because all rows are kept. The difference is that each repeated `review_id` now has exactly one `Primary review` row (ranked first by most recent purchase), so filtering on that flag gives one review per `review_id`. No empty-string comments remain (I5), and every review's `order_id` exists in orders (I1). The 10 coincidental identical records are left untouched (I10).

| Order Reviews Silver Transformation | 
|:--------------------:|
| ![Order Reviews Silver Transformation ](images/silver_order_reviews_transformation.png)|

---






## Gold Layer: Star Schema

**Why:** Analysts need a simple, consistent model they can join without knowing about the cleaning that happened underneath.

**What I did:** Created the Gold layer as views over Silver in `scripts/gold/ddl_gold.sql`, using surrogate keys in the dimensions and role-playing date keys in the facts. Unlike Silver, no data is cleaned here: Gold reshapes already-checked data into a star schema, and carries the Silver `c_` flags into the facts so analysts can filter on them.

| Type | Table | Grain |
|------|-------|-------|
| Dimension | `dim_customers` | One row per `customer_id` (one per order), with `customer_unique_id`, location and coordinates |
| | `dim_sellers` | One row per seller, with location and coordinates |
| | `dim_products` | One row per product, with the English category name |
| | `dim_dates` | One row per calendar day, 2015 to 2020 |
| | `dim_order_status` | One row per order status, with stage number, stage group and revenue/completed flags |
| | `dim_payment_methods` | One row per payment type, with payment group |
| Fact | `fact_orders` | One row per order, with four role-playing date keys |
| | `fact_order_items` | One row per order item |
| | `fact_order_payments` | One row per payment |
| | `fact_order_reviews` | One row per review record, with the primary-review flag |

![Olist Star Schema](images/Olist_Data_Model.drawio.png)

The four fact tables share dimensions but are never joined to each other directly, because joining orders, items and payments multiplies rows. `order_id` is carried in each fact as a degenerate dimension.

### Results; Silver to Gold

- A star schema of **6 dimensions and 4 facts**, all built as views over the Silver tables.
- Every Silver data-quality flag is carried into the facts, so quality filtering is a simple `WHERE` clause rather than rework.
- The checks on Gold also exposed a performance issue: the dimensions use `ROW_NUMBER()` keys inside views, and joining a fact back to several of them can be very slow. This is listed as a next step below.

### Checks on Gold

Gold is validated with `tests/quality_checks_gold.sql`, one section per Gold table. Because Gold reshapes data rather than cleaning it, these checks confirm that the model is sound rather than discover new problems:

| Section | Table | What is verified | Expectation |
|---------|-------|------------------|-------------|
| A | `dim_products` | Surrogate key unique (A1); no product with a NULL English category is labelled `Complete metadata` (A2) | No rows |
| B, C | `dim_customers`, `dim_sellers` | Surrogate key unique (B1, C1); NULL coordinates only where `c_geo_source = 'Derived'` (B2, C2) | No rows |
| D, E, F | `dim_dates`, `dim_order_status`, `dim_payment_methods` | Keys unique (D1, E1, F1) | No rows |
| G | `fact_order_payments` | Every `payment_type_key` and `customer_key` exists in its dimension (G1); no NULL foreign keys (G2) | No rows |
| H | `fact_orders` | Every order status key and date key exists in its dimension (H1); no NULL customer, status or purchase date keys (H2) | No rows |
| I | `fact_order_reviews` | Every customer and date key exists in its dimension (I1); no NULL customer or date keys (I2) | No rows |
| J | `fact_order_items` | Every customer, product, seller and shipping-limit date key exists in its dimension, and none is NULL (J1) | No rows |

For `fact_orders`, only the purchase-date key is required to be non-NULL. The approval, carrier and delivery date keys are legitimately NULL for orders that have not reached those stages, which Silver already validated.


---

# Recommendations for Using the Gold Layer

These are the rules I established while cleaning the data. They keep later analysis consistent:

- **Build revenue from `fact_order_items`**, not from orders. Many canceled and unavailable orders legitimately have no items.
- **Exclude `Invalid` orders from delivery and lead-time metrics only.** Their price and product data is still valid for revenue, so do not remove them wholesale.
- **Handle rapid repeat orders before counting purchases or purchase frequency.** They would inflate order counts and any frequency-based customer metric.
- **Use only `Primary review` rows for review scores**, to avoid counting a duplicated review more than once.
- **Use `customer_unique_id`, not `customer_id`**, to identify a person, because `customer_id` is generated per order.
- **Exclude `Derived` zip codes from maps and distance calculations**, because their coordinates are NULL.

---

# Summary

I built a three-layer SQL Server data warehouse on the Olist dataset. The Bronze layer preserves the raw data, the Silver layer cleans it and flags problem records with documented evidence-based decisions, and the Gold layer exposes a star schema that can be queried directly. Test scripts for the Silver and Gold layers record what each check expects, what it found and what was decided.

**Limitations and next steps:**

- The Gold dimension keys come from `ROW_NUMBER()` inside views, which is recomputed on each query and can be slow when facts are joined back to the dimensions. Materialising the dimensions as indexed tables is the planned fix.
- Dimensions do not yet include an "Unknown" member, so facts with an unmatched key show NULL.
- `payment_installments = 0` is set to 1 on an assumption, not on proof.
- The rapid-repeat-order threshold (60 seconds) is a judgement call and should be validated.
- Business recommendations will come from the analysis in Part 2.

## Part 2 (planned): Analysis on the Gold Layer

<!-- TODO: decide the deliverable (Power BI dashboard, SQL query set, or both) and link it here. -->

Candidate topics, based on the questions in the Business Problem: revenue trends, delivery performance, customer purchase behaviour, and review satisfaction.

---

# Technologies Used

- Microsoft SQL Server (T-SQL)
- Stored procedures, views, window functions and `BULK INSERT`
- Git and GitHub

---

# Repository Structure

```text
ecommerce-data-warehouse/
│
├── dataset/
│   ├── ecommerce_system/
│   ├── product_information_system/
│   └── seller_logistic_system/
│
├── scripts/
│   ├── init_database.sql
│   ├── bronze/
│   │   ├── ddl_bronze.sql
│   │   └── proc_load_bronze.sql
│   ├── silver/
│   │   ├── ddl.silver.sql
│   │   └── proc_load_silver.sql
│   └── gold/
│       └── ddl_gold.sql
│
├── tests/
│   ├── quality_checks_silver.sql
│   └── quality_checks_gold.sql
│
├── LICENSE
└── README.md
```

---

# How to Run the Project

You need Microsoft SQL Server and a client such as SQL Server Management Studio.

1. Run `scripts/init_database.sql`. **Warning:** it drops and recreates a database called `DataWarehouse`.
2. Run `scripts/bronze/ddl_bronze.sql`.
3. Open `scripts/bronze/proc_load_bronze.sql` and **change the hard-coded file paths** in each `BULK INSERT` to where the CSV files are on your machine (the `dataset/` folder), then run it and execute:

   ```sql
   EXEC bronze.load_bronze;
   ```

4. Run `scripts/silver/ddl.silver.sql`, then `scripts/silver/proc_load_silver.sql`, and execute:

   ```sql
   EXEC silver.load_silver;
   ```

5. Run `tests/quality_checks_silver.sql` and compare each result with its expectation.
6. Run `scripts/gold/ddl_gold.sql`, then `tests/quality_checks_gold.sql`.

---

# License

This project is released under the MIT License (see `LICENSE`). The Olist dataset has its own terms on Kaggle.

# Author

<!-- TODO: add your name and links (GitHub, LinkedIn) -->


