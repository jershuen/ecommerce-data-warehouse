/*
===============================================================================
DDL Script: Create Gold Views
===============================================================================
Script Purpose:
    This script creates the Gold Layer (star Schema) on top of the Silver Layer.
	Views are live queries, so this is a plain script and not a stored procedure.	
	The schema of the views can be found in images folder for reference.
    Each view performs transformations and combines data from the Silver layer
    to produce a clean, enriched, and business-ready dataset.

Usage:
    - These views can be queried directly for analytics and reporting.

Table Prefixes (groups tables by domain)
   dim_  : dimension tables/ views
   fact_ : fact tables/ views

Run Order (dependencies matter)
	1. gold.dim_products
	2. gold.dim_customers
	3. gold.dim_sellers
	4. gold.dim_dates_table (physical table) -> gold.dim_dates (view on it)
	5. gold.dim_order_status
	6. gold.dim_payment_methods
	7. gold.fact_order_payments
	8. gold.fact_orders
	9. gold.fact_order_reviews
	10. gold.fact_order_items
===============================================================================
*/


--==========================================
-- 1. Create Dimension: gold.dim_products
--==========================================
IF OBJECT_ID('gold.dim_products', 'V') IS NOT NULL
	DROP VIEW gold.dim_products;
GO
CREATE VIEW gold.dim_products AS
SELECT 
ROW_NUMBER() OVER (ORDER BY p.product_id) AS product_key, -- surrogate key to make each record unique for dimension tables
p.product_id,
pe.product_category_name_english,
p.product_name_length,
p.product_description_length,
p.product_photos_qty,
p.product_weight_g,
p.product_length_cm,
p.product_height_cm,
p.product_width_cm,
c_metadata_status
FROM silver.pim_products p
LEFT JOIN silver.pim_product_category_name_translation pe
ON p.product_category_name = pe.product_category_name
;
GO

--==========================================
-- 2. Create Dimension: gold.dim_customers
--==========================================
IF OBJECT_ID('gold.dim_customers', 'V') IS NOT NULL
	DROP VIEW gold.dim_customers;
GO
CREATE VIEW gold.dim_customers AS
SELECT 
ROW_NUMBER() OVER (ORDER BY c.customer_id) AS customer_key,
c.customer_id,
c.customer_unique_id,
c.customer_zip_code_prefix,
g.geolocation_lat,
g.geolocation_lng,
c.customer_city,
c.customer_state,
g.c_geo_source
FROM silver.ecom_customers c
LEFT JOIN silver.slm_geolocation g
ON c.customer_zip_code_prefix = g.geolocation_zip_code_prefix
;
GO

--==========================================
-- 3. Create Dimension: gold.dim_sellers
--==========================================
IF OBJECT_ID('gold.dim_sellers', 'V') IS NOT NULL
	DROP VIEW gold.dim_sellers;
GO
CREATE VIEW gold.dim_sellers AS
SELECT 
ROW_NUMBER() OVER (ORDER BY s.seller_id) AS seller_key,
s.seller_id,
s.seller_zip_code_prefix,
g.geolocation_lat,
g.geolocation_lng,
s.seller_city,
s.seller_state,
g.c_geo_source
FROM silver.slm_sellers s
LEFT JOIN silver.slm_geolocation g
ON s.seller_zip_code_prefix = g.geolocation_zip_code_prefix
;
GO

--==========================================
-- 4. Create Dimension: gold.dim_dates
--==========================================
-- Creating temporary table gold.dim_dates_table to bypass recursion limit
IF OBJECT_ID('gold.dim_dates_table', 'U') IS NOT NULL
	DROP TABLE gold.dim_dates_table;
CREATE TABLE gold.dim_dates_table(
	date_key INT, 
	full_date DATE NOT NULL,
	year_number INT,
	quarter_number INT,
	month_number INT,
	month_name NVARCHAR(20),
	day_number INT,
	day_of_week_name NVARCHAR(20),
	is_weekend BIT
	);

WITH date_series AS(
	SELECT CAST('20150101' AS DATE) AS full_date
	UNION ALL
	-- Recursive member: add one day until cutoff date
	SELECT DATEADD(DAY, 1, full_date)
	FROM date_series
	WHERE full_date < CAST('20201231' AS DATE)
)

INSERT INTO gold.dim_dates_table(
	date_key, 
	full_date,
	year_number,
	quarter_number,
	month_number,
	month_name,
	day_number,
	day_of_week_name,
	is_weekend)

SELECT 
CONVERT(INT, CONVERT(CHAR(8), full_date, 112)) AS date_key,
full_date,
YEAR(full_date) AS year_number,
CASE WHEN MONTH(full_date) <=3 THEN 1
	WHEN MONTH(full_date) <=6 THEN 2
	WHEN MONTH(full_date) <=9 THEN 3
	ELSE 4
END AS quarter_number,
MONTH(full_date) AS month_number,
DATENAME(MONTH, full_date) AS month_name,
DAY(full_date) AS day_number,
DATENAME(WEEKDAY, full_date) AS day_of_week_name,
CASE WHEN DATENAME(WEEKDAY, full_date) IN ('Saturday','Sunday')
	THEN '1'
	ELSE '0'
END AS is_weekend
FROM date_series
OPTION (MAXRECURSION 0);
GO

-- creating view gold.dim_dates
IF OBJECT_ID('gold.dim_dates', 'V') IS NOT NULL
	DROP VIEW gold.dim_dates;
GO
CREATE VIEW gold.dim_dates AS 
SELECT
date_key, 
full_date,
year_number,
quarter_number,
month_number,
month_name,
day_number,
day_of_week_name,
is_weekend
FROM gold.dim_dates_table
;
GO

--==========================================
-- 5. Create Dimension: gold.dim_order_status
--==========================================
IF OBJECT_ID('gold.dim_order_status', 'V') IS NOT NULL
	DROP VIEW gold.dim_order_status;
GO
CREATE VIEW gold.dim_order_status AS
SELECT *
FROM (VALUES
			(1,'created', 1, 'Pre-shipment', 0, 0, 'Order created'),
			(2,'approved', 2, 'Pre-shipment', 0, 0, 'Order approved'),
			(3,'invoiced', 3, 'Pre-shipment', 0, 0, 'Invoice generated'),
			(4,'processing', 4, 'Pre-shipment', 0, 0, 'Order being processed'),
			(5,'shipped', 5, 'In transit', 0, 0, 'Order handed over for delivery'),
			(6,'delivered', 6, 'Completed', 1, 1, 'Order delivered'),
			(7,'canceled', 7, 'Failed', 0, 0, 'Order canceled'),
			(8,'unavailable', 8, 'Failed', 0, 0, 'Order unavailable') )
AS temp_virtual_table(order_status_key, 
						order_status,
						stage_number, 
						stage_group, 
						is_completed, 
						is_revenue_counting, 
						status_description)
;
GO

--==========================================
-- 6. Create Dimension: gold.dim_payment_methods
--==========================================
IF OBJECT_ID('gold.dim_payment_methods', 'V') IS NOT NULL
	DROP VIEW gold.dim_payment_methods;
GO
CREATE VIEW gold.dim_payment_methods AS
SELECT *
FROM (VALUES
			(1, 'credit_card', 'Card', 1, 0),
			(2, 'debit_card', 'Card', 0, 0),
			(3, 'boleto', 'Cash-like', 0, 0),
			(4, 'voucher', 'Voucher', 0, 0),
			(5, 'not_defined', 'Unknown', 0, 1) )
AS temp_virtual_table(payment_type_key, 
						payment_type,
						payment_group, 
						is_installment_capable, 
						is_unknown)
;
GO

--==========================================
-- 7. Create Fact Table: gold.fact_order_payments
--==========================================
IF OBJECT_ID('gold.fact_order_payments', 'V') IS NOT NULL
	DROP VIEW gold.fact_order_payments;
GO
CREATE VIEW gold.fact_order_payments AS
SELECT 
c.customer_key,
p.order_id,
p.payment_sequential,
pm.payment_type_key,
p.payment_installments,
p.payment_value,
o.c_delivery_timestamp_validity,
o.c_canceled_order_validity,
o.c_date_order_validity,
o.c_order_item_validity,
o.c_order_payment_validity,
o.c_order_rapid_check,
o.c_overall_data_quality
FROM silver.ecom_order_payments p

-- Join customer_key
LEFT JOIN silver.ecom_orders o
ON p.order_id = o.order_id
LEFT JOIN gold.dim_customers c
ON o.customer_id = c.customer_id

-- Join payment_key
LEFT JOIN gold.dim_payment_methods pm
ON p.payment_type = pm.payment_type
;
GO
		
--==========================================
-- 8. Create Fact Table: gold.fact_orders
--==========================================
IF OBJECT_ID('gold.fact_orders', 'V') IS NOT NULL
	DROP VIEW gold.fact_orders;
GO
CREATE VIEW gold.fact_orders AS
SELECT 
c.customer_key,
o.order_id,
os.order_status_key,
CONVERT(INT, CONVERT(CHAR(8), o.order_purchase_timestamp, 112)) AS order_purchase_date_key,
o.order_purchase_timestamp,
CONVERT(INT, CONVERT(CHAR(8), o.order_approved_at, 112)) AS order_approved_date_key,
o.order_approved_at,
CONVERT(INT, CONVERT(CHAR(8), o.order_delivered_carrier_date, 112)) AS order_delivered_carrier_date_key,
o.order_delivered_carrier_date,
CONVERT(INT, CONVERT(CHAR(8), o.order_delivered_customer_date, 112)) AS order_delivered_customer_date_key,
o.order_delivered_customer_date,
o.order_estimated_delivery_date,
o.c_delivery_timestamp_validity,
o.c_canceled_order_validity,
o.c_date_order_validity,
o.c_order_item_validity,
o.c_order_payment_validity,
o.c_order_rapid_check,
o.c_overall_data_quality
FROM silver.ecom_orders o

-- Join customer_key
LEFT JOIN gold.dim_customers c
ON o.customer_id = c.customer_id

-- Join order_status_key
LEFT JOIN gold.dim_order_status os
ON o.order_status = os.order_status
;
GO

--==========================================
-- 9. Create Fact Table: gold.fact_order_reviews
--==========================================
IF OBJECT_ID('gold.fact_order_reviews', 'V') IS NOT NULL
	DROP VIEW gold.fact_order_reviews;
GO
CREATE VIEW gold.fact_order_reviews AS
SELECT 
c.customer_key,
r.review_id,
r.order_id,
r.review_score,
r.review_comment_title,
r.review_comment_message,
CONVERT(INT, CONVERT(CHAR(8), r.review_creation_date, 112)) AS review_creation_date_key,
r.review_creation_date,
CONVERT(INT, CONVERT(CHAR(8), r.review_answer_timestamp, 112)) AS review_answer_date_key,
r.review_answer_timestamp,
r.c_is_primary_review
FROM silver.ecom_order_reviews r

-- Join customer_key
LEFT JOIN silver.ecom_orders o
ON r.order_id = o.order_id
LEFT JOIN gold.dim_customers c
ON o.customer_id = c.customer_id
;
GO

--==========================================
-- 10. Create Fact Table: gold.fact_order_items
--==========================================
IF OBJECT_ID('gold.fact_order_items', 'V') IS NOT NULL
	DROP VIEW gold.fact_order_items;
GO
CREATE VIEW gold.fact_order_items AS
SELECT 
c.customer_key,
i.order_id,
i.order_item_id,
p.product_key,
s.seller_key,
CONVERT(INT, CONVERT(CHAR(8), i.shipping_limit_date, 112)) AS shipping_limit_date_key,
i.shipping_limit_date,
i.price,
i.freight_value
FROM silver.ecom_order_items i

-- Join product_key
LEFT JOIN gold.dim_products p
ON i.product_id = p.product_id

-- Join customer_key
LEFT JOIN silver.ecom_orders o
ON i.order_id = o.order_id
LEFT JOIN gold.dim_customers c
ON o.customer_id = c.customer_id

-- Join seller_key
LEFT JOIN gold.dim_sellers s
ON i.seller_id = s.seller_id
;
		
