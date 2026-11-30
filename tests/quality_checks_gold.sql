/*
===============================================================================
Quality Checks
===============================================================================
Script Purpose:
    This script performs quality checks to validate the integrity, consistency,
    and accuracy of the Gold Layer. These checks ensure:
    - Uniqueness of surrogate keys in dimension tables.
    - Referential integrity between fact and dimension tables.
    - Catching missed keys in dimension tables referenced by fact tables.

Usage Notes:
    - Investigate and resolve any discrepancies found during the checks.

How to read a check:
    <ID> | <aspect tags> <what is checked>
    Expectation : what a healthy table returns
    Result      : what the query returned

Table of contents:
    A. gold.dim_products                 B. gold.dim_customers
    C. gold.dim_sellers                  D. gold.dim_dates
    E. gold.dim_order_status             F. gold.dim_payment_methods
    G. gold.fact_order_payments          H. gold.fact_orders
    I. gold.fact_order_reviews           J. gold.fact_order_items
===============================================================================
*/

--=============================================
-- A. Checking gold.dim_products
--=============================================
-- A1 | [DUP] Checking for duplicate product keys
-- Expectation: No results
SELECT product_key, COUNT(*)
FROM gold.dim_products
GROUP BY product_key HAVING COUNT(*)>1
;

-- A2 | [NULL] Checking if rows with NULLS in product_category_name_english do not have complete metadata status. 
-- Expectation: No results
SELECT * 
FROM gold.dim_products
WHERE product_category_name_english IS NULL
AND c_metadata_status = 'Complete metadata'
;

--=============================================
-- B. Checking gold.dim_customers
--=============================================
-- B1 | [DUP] Checking for duplicate customer_key
-- Expectation: No result
SELECT customer_key, COUNT(*)
FROM gold.dim_customers
GROUP BY customer_key HAVING COUNT(*)>1
;

-- B2 | [NULL] Checking that NULLS in geolocational langtitude and longtitude have c_geo_source as 'Derived' (as these zipcodes dont exist in reference geolocation table, hence have NULL in longtitude and latitude)
-- Expectation: No results
SELECT * 
FROM gold.dim_customers
WHERE (geolocation_lat IS NULL 
OR geolocation_lng IS NULL)
AND c_geo_source = 'Reference'
;


--=============================================
-- C. Checking gold.dim_sellers
--=============================================
-- C1 | [DUP] Checking for duplicate seller_key
-- Expectation: No result
SELECT seller_key, COUNT(*)
FROM gold.dim_sellers
GROUP BY seller_key HAVING COUNT(*)>1
;

-- C2 | [NULL] Checking that NULLS in geolocational langtitude and longtitude have c_geo_source as 'Derived' (as these zipcodes dont exist in reference geolocation table, hence have NULL in longtitude and latitude)
-- Expectation: No results
SELECT * 
FROM gold.dim_sellers
WHERE (geolocation_lat IS NULL 
OR geolocation_lng IS NULL)
AND c_geo_source = 'Reference'
;


--=============================================
-- D. Checking gold.dim_dates
--=============================================
-- D1 | [DUP] Checking for duplicate date_key
-- Expectation: No results
SELECT date_key, COUNT(*)
FROM gold.dim_dates
GROUP BY date_key HAVING COUNT(*)>1
;

--=============================================
-- E. gold.dim_order_status
--=============================================
-- E1 | [DUP] Checking for duplicate order_status_key
-- Expectation: No results
SELECT order_status_key, COUNT(*)
FROM gold.dim_order_status
GROUP BY order_status_key HAVING COUNT(*)>1
;

--=============================================
-- F. Checking gold.dim_payment_methods
--=============================================
-- F1 | [DUP] Checking for duplicate payment_type_key
-- Expectation: No results
SELECT payment_type_key, COUNT(*)
FROM gold.dim_payment_methods
GROUP BY payment_type_key HAVING COUNT(*)>1
;

--=============================================
-- G. Checking gold.fact_order_payments
--=============================================
-- G1 | [REF] Checking if every payment_type_key and customer_key referenced by fact table can be found in corresponding Gold dimension tables
-- Expectation: No results
SELECT *
FROM gold.fact_order_payments p
LEFT JOIN gold.dim_payment_methods pm
ON p.payment_type_key = pm.payment_type_key
LEFT JOIN gold.dim_customers c
ON p.customer_key = c.customer_key
WHERE pm.payment_type_key IS NULL OR c.customer_key IS NULL
;

-- G2 | [NULL] Checking for NULLS in FK1, 2: customer_key and payment_type_key after joining.
-- Expectation: No result
SELECT * 
FROM gold.fact_order_payments
WHERE customer_key IS NULL
OR payment_type_key IS NULL
;

--=============================================
-- H. Checking gold.fact_orders
--=============================================
-- H1 | [REF] Checking if every order_status_key and role-playing date_keys referenced by fact table can be found in corresponding Gold dimension tables
-- Expectation: No results
SELECT * 
FROM gold.fact_orders o
LEFT JOIN gold.dim_customers c
ON o.customer_key = c.customer_key
LEFT JOIN gold.dim_order_status os
ON o.order_status_key = os.order_status_key
LEFT JOIN gold.dim_dates dp
ON o.order_purchase_date_key = dp.date_key
LEFT JOIN gold.dim_dates da
ON o.order_approved_date_key = da.date_key
LEFT JOIN gold.dim_dates dc
ON o.order_delivered_carrier_date_key = dc.date_key
LEFT JOIN gold.dim_dates dd
ON o.order_delivered_customer_date_key = dd.date_key
WHERE c.customer_key IS NULL
OR os.order_status_key IS NULL
OR dp.date_key IS NULL
OR (o.order_approved_date_key IS NOT NULL AND da.date_key IS NULL)
OR (o.order_delivered_carrier_date_key IS NOT NULL AND dc.date_key IS NULL)
OR (o.order_delivered_customer_date_key IS NOT NULL AND dd.date_key IS NULL)
;

-- H2 | [NULL] Checking for NULLS in FK1,2, 3: customer_key, order_status_key and order_purchase_date_key (FK4,5,6 will have NULLS depending on its order status, which is validated in silver layer already)
-- Expectation: No result
SELECT * 
FROM gold.fact_orders
WHERE customer_key IS NULL
OR order_status_key IS NULL
OR order_purchase_date_key IS NULL 
;

--=============================================
-- I. Checking gold.fact_order_review
--=============================================
-- I1 | [REF] Checking if every customer_key and role-playing date_keys referenced by fact table can be found in corresponding Gold dimension tables
-- Expectation: No results
SELECT * 
FROM gold.fact_order_reviews r
LEFT JOIN gold.dim_customers c
ON r.customer_key = c.customer_key
LEFT JOIN gold.dim_dates dc
ON r.review_creation_date_key = dc.date_key
LEFT JOIN gold.dim_dates da
ON r.review_answer_date_key = da.date_key
WHERE c.customer_key IS NULL
OR dc.date_key IS NULL
OR da.date_key IS NULL
;

-- I2 | [NULL] Checking for NULLS in FK1,2, 3: customer_key, review_creation_date_key and review_answer_date_key
SELECT * FROM gold.fact_order_reviews
WHERE customer_key IS NULL
OR review_creation_date_key IS NULL
OR review_answer_date_key IS NULL
;


--=============================================
-- J. Checking gold.fact_order_items
--=============================================
-- J1 | [REF] Checking if every customer_key and role-playing date_keys referenced by fact table can be found in corresponding Gold dimension tables
-- Expectation: No results
SELECT COUNT_BIG(*) 
FROM gold.fact_order_items oi
LEFT JOIN gold.dim_products p
ON oi.product_key = p.product_key
LEFT JOIN gold.dim_customers c
ON oi.customer_key = c.customer_key
LEFT JOIN gold.dim_sellers s
ON oi.seller_key = s.seller_key
LEFT JOIN gold.dim_dates d
ON oi.shipping_limit_date_key = d.date_key 
WHERE c.customer_key IS NULL
OR p.product_key IS NULL
OR s.seller_key IS NULl
OR d.date_key IS NULL
;
-- takes forever to load


-- J2 [NULL] Checking for NULLS in Fk1,2,3,4: customer_key, product_key, seller_key and shipping_limit_date_key
-- Expectation: No results
SELECT * 
FROM gold.fact_order_items
WHERE customer_key IS NULL
OR product_key iS NULL
OR seller_key IS NULL
OR shipping_limit_date_key IS NULL
;


