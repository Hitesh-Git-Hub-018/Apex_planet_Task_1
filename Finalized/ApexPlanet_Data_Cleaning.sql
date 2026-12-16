/*
ApexPlanet - Data Profiling and Cleaning
Database: apex_planet
Source table: raw (preserved; never modified)
Output table: cleaned
Target: MySQL 8.0+ / MySQL Workbench

IMPORTANT:
1. Confirm that apex_planet.raw contains the uploaded 1,000-row dataset.
2. This script drops/recreates ONLY the output table named cleaned.
3. It does not UPDATE, DELETE, or ALTER raw.
4. Age NULLs are retained. Missing City values become 'Unknown'.
5. Repeated Order_ID values are flagged, not deleted.
*/

USE apex_planet;

-- =========================================================
-- SECTION 1: DATABASE AND DATASET INSPECTION
-- =========================================================

SELECT DATABASE() AS current_database;

SHOW TABLES;
DESCRIBE raw;

SELECT COUNT(*) AS original_rows FROM raw;

SELECT *
FROM raw
LIMIT 10;

-- =========================================================
-- SECTION 2: INITIAL DATA PROFILING
-- =========================================================

-- Count distinct values in important identifier and category columns.
SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT Order_ID) AS distinct_order_ids,
    COUNT(DISTINCT Customer_ID) AS distinct_customers,
    COUNT(DISTINCT Product) AS distinct_products,
    COUNT(DISTINCT Category) AS distinct_categories,
    COUNT(DISTINCT City) AS distinct_cities
FROM raw;

-- Numeric summary statistics.
SELECT
    MIN(Age) AS min_age,
    MAX(Age) AS max_age,
    AVG(Age) AS average_age,
    MIN(Quantity) AS min_quantity,
    MAX(Quantity) AS max_quantity,
    AVG(Quantity) AS average_quantity,
    MIN(Unit_Price) AS min_unit_price,
    MAX(Unit_Price) AS max_unit_price,
    AVG(Unit_Price) AS average_unit_price,
    MIN(Total_Sales) AS min_total_sales,
    MAX(Total_Sales) AS max_total_sales,
    AVG(Total_Sales) AS average_total_sales
FROM raw;

-- Date range. Assumes Order_Date is stored as a DATE or ISO YYYY-MM-DD text.
SELECT
    MIN(CAST(Order_Date AS DATE)) AS earliest_order_date,
    MAX(CAST(Order_Date AS DATE)) AS latest_order_date
FROM raw;

-- =========================================================
-- SECTION 3: MISSING VALUE ANALYSIS
-- =========================================================

-- Missing values in all columns.
-- NULLIF(TRIM(...),'') also treats empty/space-only text as missing.
SELECT
    SUM(Order_ID IS NULL OR TRIM(Order_ID) = '') AS missing_Order_ID,
    SUM(Order_Date IS NULL OR TRIM(CAST(Order_Date AS CHAR)) = '') AS missing_Order_Date,
    SUM(Customer_ID IS NULL OR TRIM(Customer_ID) = '') AS missing_Customer_ID,
    SUM(Customer_Name IS NULL OR TRIM(Customer_Name) = '') AS missing_Customer_Name,
    SUM(Age IS NULL) AS missing_Age,
    SUM(Gender IS NULL OR TRIM(Gender) = '') AS missing_Gender,
    SUM(City IS NULL OR TRIM(City) = '') AS missing_City,
    SUM(Product IS NULL OR TRIM(Product) = '') AS missing_Product,
    SUM(Category IS NULL OR TRIM(Category) = '') AS missing_Category,
    SUM(Quantity IS NULL) AS missing_Quantity,
    SUM(Unit_Price IS NULL) AS missing_Unit_Price,
    SUM(Total_Sales IS NULL) AS missing_Total_Sales
FROM raw;

-- Missing-value percentages for the two columns with observed missingness.
SELECT
    'Age' AS column_name,
    SUM(Age IS NULL) AS missing_records,
    ROUND(100.0 * SUM(Age IS NULL) / COUNT(*), 2) AS missing_percentage
FROM raw
UNION ALL
SELECT
    'City',
    SUM(City IS NULL OR TRIM(City) = ''),
    ROUND(100.0 * SUM(City IS NULL OR TRIM(City) = '') / COUNT(*), 2)
FROM raw;

-- =========================================================
-- SECTION 4: DUPLICATE ANALYSIS
-- =========================================================

-- Fully duplicated rows: all 12 original fields must match.
SELECT
    Order_ID, Order_Date, Customer_ID, Customer_Name, Age, Gender,
    City, Product, Category, Quantity, Unit_Price, Total_Sales,
    COUNT(*) AS copies
FROM raw
GROUP BY
    Order_ID, Order_Date, Customer_ID, Customer_Name, Age, Gender,
    City, Product, Category, Quantity, Unit_Price, Total_Sales
HAVING COUNT(*) > 1;

-- Repeated Order_ID values. Repeated identifiers are investigated, not
-- automatically deleted, because each row may represent a separate sale.
SELECT Order_ID, COUNT(*) AS records_using_id
FROM raw
GROUP BY Order_ID
HAVING COUNT(*) > 1
ORDER BY records_using_id DESC;

-- Inspect all rows associated with repeated Order_ID values.
SELECT *
FROM raw
WHERE Order_ID IN (
    SELECT Order_ID
    FROM raw
    GROUP BY Order_ID
    HAVING COUNT(*) > 1
)
ORDER BY Order_ID, Order_Date;

-- =========================================================
-- SECTION 5: FORMATTING AND STANDARDIZATION CHECKS
-- =========================================================

-- Leading/trailing whitespace in text columns.
SELECT
    SUM(Order_ID <> TRIM(Order_ID)) AS Order_ID_whitespace,
    SUM(Customer_ID <> TRIM(Customer_ID)) AS Customer_ID_whitespace,
    SUM(Customer_Name <> TRIM(Customer_Name)) AS Customer_Name_whitespace,
    SUM(Gender <> TRIM(Gender)) AS Gender_whitespace,
    SUM(City <> TRIM(City)) AS City_whitespace,
    SUM(Product <> TRIM(Product)) AS Product_whitespace,
    SUM(Category <> TRIM(Category)) AS Category_whitespace
FROM raw;

-- Actual category values for checking inconsistent spelling/capitalization.
SELECT 'Gender' AS column_name, Gender AS observed_value, COUNT(*) AS records
FROM raw GROUP BY Gender
UNION ALL
SELECT 'City', City, COUNT(*) FROM raw GROUP BY City
UNION ALL
SELECT 'Product', Product, COUNT(*) FROM raw GROUP BY Product
UNION ALL
SELECT 'Category', Category, COUNT(*) FROM raw GROUP BY Category
ORDER BY column_name, observed_value;

-- Date strings that cannot be interpreted as dates.
SELECT Order_Date
FROM raw
WHERE Order_Date IS NOT NULL
  AND CAST(Order_Date AS DATE) IS NULL;

-- Check whether each product maps to more than one category.
SELECT Product, COUNT(DISTINCT Category) AS category_count
FROM raw
GROUP BY Product
HAVING COUNT(DISTINCT Category) > 1;

-- =========================================================
-- SECTION 6: OUTLIER AND LOGICAL VALIDATION
-- =========================================================

-- IQR boundaries for Total_Sales.
-- MySQL does not provide a universally available PERCENTILE_CONT function.
-- This calculates interpolated Q1/Q3 from ordered row positions (same method
-- used by common statistical software for linear percentile interpolation).
WITH ranked_sales AS (
    SELECT
        Total_Sales,
        ROW_NUMBER() OVER (ORDER BY Total_Sales) AS rn,
        COUNT(*) OVER () AS n
    FROM raw
    WHERE Total_Sales IS NOT NULL
),
positions AS (
    SELECT
        MAX(n) AS n,
        1 + (MAX(n) - 1) * 0.25 AS q1_position,
        1 + (MAX(n) - 1) * 0.75 AS q3_position
    FROM ranked_sales
),
quartiles AS (
    SELECT
        (SELECT Total_Sales FROM ranked_sales
         WHERE rn = FLOOR(p.q1_position))
        + (p.q1_position - FLOOR(p.q1_position))
        * (
            (SELECT Total_Sales FROM ranked_sales
             WHERE rn = CEIL(p.q1_position))
            - (SELECT Total_Sales FROM ranked_sales
               WHERE rn = FLOOR(p.q1_position))
          ) AS q1,
        (SELECT Total_Sales FROM ranked_sales
         WHERE rn = FLOOR(p.q3_position))
        + (p.q3_position - FLOOR(p.q3_position))
        * (
            (SELECT Total_Sales FROM ranked_sales
             WHERE rn = CEIL(p.q3_position))
            - (SELECT Total_Sales FROM ranked_sales
               WHERE rn = FLOOR(p.q3_position))
          ) AS q3
    FROM positions AS p
),
bounds AS (
    SELECT
        q1,
        q3,
        q1 - 1.5 * (q3 - q1) AS lower_bound,
        q3 + 1.5 * (q3 - q1) AS upper_bound
    FROM quartiles
)
SELECT
    bounds.q1,
    bounds.q3,
    bounds.lower_bound,
    bounds.upper_bound,
    SUM(CASE WHEN ranked_sales.Total_Sales < bounds.lower_bound
               OR ranked_sales.Total_Sales > bounds.upper_bound
             THEN 1 ELSE 0 END) AS potential_outlier_records
FROM ranked_sales
CROSS JOIN bounds
GROUP BY bounds.q1, bounds.q3, bounds.lower_bound, bounds.upper_bound;

-- Display the potential Total_Sales outlier records.
WITH ranked_sales AS (
    SELECT
        Order_ID, Order_Date, Product, Quantity, Unit_Price, Total_Sales,
        ROW_NUMBER() OVER (ORDER BY Total_Sales) AS rn,
        COUNT(*) OVER () AS n
    FROM raw
    WHERE Total_Sales IS NOT NULL
),
positions AS (
    SELECT
        1 + (MAX(n) - 1) * 0.25 AS q1_position,
        1 + (MAX(n) - 1) * 0.75 AS q3_position
    FROM ranked_sales
),
quartiles AS (
    SELECT
        (SELECT Total_Sales FROM ranked_sales WHERE rn = FLOOR(p.q1_position))
        + (p.q1_position - FLOOR(p.q1_position))
        * ((SELECT Total_Sales FROM ranked_sales WHERE rn = CEIL(p.q1_position))
           - (SELECT Total_Sales FROM ranked_sales WHERE rn = FLOOR(p.q1_position))) AS q1,
        (SELECT Total_Sales FROM ranked_sales WHERE rn = FLOOR(p.q3_position))
        + (p.q3_position - FLOOR(p.q3_position))
        * ((SELECT Total_Sales FROM ranked_sales WHERE rn = CEIL(p.q3_position))
           - (SELECT Total_Sales FROM ranked_sales WHERE rn = FLOOR(p.q3_position))) AS q3
    FROM positions AS p
)
SELECT ranked_sales.*
FROM ranked_sales
CROSS JOIN quartiles
WHERE ranked_sales.Total_Sales < quartiles.q1 - 1.5 * (quartiles.q3 - quartiles.q1)
   OR ranked_sales.Total_Sales > quartiles.q3 + 1.5 * (quartiles.q3 - quartiles.q1)
ORDER BY ranked_sales.Total_Sales DESC;

-- Check impossible/invalid business values.
SELECT *
FROM raw
WHERE (Age IS NOT NULL AND (Age < 0 OR Age > 100))
   OR (Quantity IS NOT NULL AND Quantity <= 0)
   OR (Unit_Price IS NOT NULL AND Unit_Price <= 0)
   OR (Total_Sales IS NOT NULL AND Total_Sales < 0);

-- Verify Total_Sales = Quantity * Unit_Price, allowing a 1-paisa rounding tolerance.
SELECT *
FROM raw
WHERE ABS(Total_Sales - (Quantity * Unit_Price)) > 0.01;

-- =========================================================
-- SECTION 7: CREATE THE CLEANED TABLE
-- =========================================================

-- Safe rerun: only the previously generated cleaned table is replaced.
DROP TABLE IF EXISTS cleaned;

CREATE TABLE cleaned AS
SELECT
    ROW_NUMBER() OVER (
        ORDER BY
            CAST(Order_Date AS DATE), Order_ID, Customer_ID, Customer_Name,
            Age, Gender, City, Product, Category, Quantity, Unit_Price, Total_Sales
    ) AS Record_ID,

    TRIM(Order_ID) AS Order_ID,
    CAST(Order_Date AS DATE) AS Order_Date,
    TRIM(Customer_ID) AS Customer_ID,
    TRIM(Customer_Name) AS Customer_Name,

    -- Keep unknown ages as NULL; do not invent customer ages.
    Age,

    TRIM(Gender) AS Gender,

    -- Use an explicit category for missing city rather than guessing a city.
    COALESCE(NULLIF(TRIM(City), ''), 'Unknown') AS City,

    TRIM(Product) AS Product,
    TRIM(Category) AS Category,
    Quantity,
    Unit_Price,
    Total_Sales,

    -- Flag the repeated source identifier without deleting valid-looking rows.
    CASE
        WHEN COUNT(*) OVER (PARTITION BY Order_ID) > 1 THEN 'Yes'
        ELSE 'No'
    END AS Order_ID_Duplicate_Flag,

    CASE WHEN Age IS NULL THEN 'Yes' ELSE 'No' END AS Age_Missing_Flag,

    YEAR(CAST(Order_Date AS DATE)) AS Order_Year,
    MONTH(CAST(Order_Date AS DATE)) AS Order_Month

FROM raw;

-- =========================================================
-- SECTION 8: DATA TRANSFORMATION
-- =========================================================

-- The CREATE TABLE statement above performs the applicable transformations:
-- trims text, converts Order_Date to DATE, and labels missing City as Unknown.
-- Age remains NULL and is accompanied by Age_Missing_Flag.

-- =========================================================
-- SECTION 9: FEATURE ENGINEERING
-- =========================================================

-- Order_Year and Order_Month were derived from Order_Date in cleaned.
-- Record_ID is a generated row-level surrogate key.
-- No age imputation or artificial business feature has been added.

-- =========================================================
-- SECTION 10: FINAL DATA VALIDATION
-- =========================================================

DESCRIBE cleaned;

SELECT COUNT(*) AS cleaned_rows FROM cleaned;

SELECT *
FROM cleaned
ORDER BY Record_ID
LIMIT 10;

-- Missing values remaining in the cleaned table.
-- Age is intentionally allowed to remain NULL.
SELECT
    SUM(Order_ID IS NULL OR Order_ID = '') AS missing_Order_ID,
    SUM(Order_Date IS NULL) AS missing_Order_Date,
    SUM(Customer_ID IS NULL OR Customer_ID = '') AS missing_Customer_ID,
    SUM(Customer_Name IS NULL OR Customer_Name = '') AS missing_Customer_Name,
    SUM(Age IS NULL) AS missing_Age_preserved,
    SUM(Gender IS NULL OR Gender = '') AS missing_Gender,
    SUM(City IS NULL OR City = '' OR City = 'Unknown') AS unknown_City_records,
    SUM(Product IS NULL OR Product = '') AS missing_Product,
    SUM(Category IS NULL OR Category = '') AS missing_Category,
    SUM(Quantity IS NULL) AS missing_Quantity,
    SUM(Unit_Price IS NULL) AS missing_Unit_Price,
    SUM(Total_Sales IS NULL) AS missing_Total_Sales
FROM cleaned;

-- Ensure no fully duplicated rows were introduced.
SELECT COUNT(*) AS duplicate_cleaned_rows
FROM (
    SELECT Order_ID, Order_Date, Customer_ID, Customer_Name, Age, Gender,
           City, Product, Category, Quantity, Unit_Price, Total_Sales
    FROM cleaned
    GROUP BY Order_ID, Order_Date, Customer_ID, Customer_Name, Age, Gender,
             City, Product, Category, Quantity, Unit_Price, Total_Sales
    HAVING COUNT(*) > 1
) AS duplicate_groups;

-- Review flagged source Order_ID collision.
SELECT Order_ID, COUNT(*) AS records
FROM cleaned
WHERE Order_ID_Duplicate_Flag = 'Yes'
GROUP BY Order_ID;

-- Recheck sales arithmetic.
SELECT COUNT(*) AS sales_calculation_mismatches
FROM cleaned
WHERE ABS(Total_Sales - (Quantity * Unit_Price)) > 0.01;

-- =========================================================
-- SECTION 11: BEFORE-AND-AFTER COMPARISON
-- =========================================================

SELECT 'Original raw' AS dataset_name, COUNT(*) AS row_count
FROM raw
UNION ALL
SELECT 'Cleaned', COUNT(*)
FROM cleaned;

SELECT
    (SELECT COUNT(*) FROM raw) AS original_rows,
    (SELECT COUNT(*) FROM cleaned) AS cleaned_rows,
    (SELECT COUNT(*) FROM raw) - (SELECT COUNT(*) FROM cleaned) AS row_difference,
    (SELECT COUNT(*) FROM raw) AS original_columns,
    (SELECT COUNT(*) FROM cleaned) AS cleaned_columns;

-- Final output is available as apex_planet.cleaned.
-- Export it from MySQL Workbench using:
-- Right-click result grid -> Export recordset to an external file,
-- or use the Table Data Export Wizard for the cleaned table.
