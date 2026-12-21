/* ============================================================================
   ADVANCED DATABASE PROJECT
   PHASE 05 - ANALYTICAL QUERIES
   Environment : Oracle Database 11g Enterprise Edition
   Schema      : HOMEWORKU

   Prerequisites:
     - Warehouse dimensions and fact tables have been loaded and reconciled.
     - FACT_BANK_TRANSACTION is partitioned by TRANSACTION_DATE_KEY.
     - Materialized views and reporting views from Phase 04 exist.

   Important analytical definitions:
     1. Transaction branch attribution uses the SENDER_BRANCH_KEY only.
        The receiver branch is not added to sender-branch totals.
     2. Loan/payment branch analysis attributes activity to the branch on the
        payment fact row and includes loans with at least one payment in 2026.
        It is not a count of all loans originated/applied for during 2026.
     3. Transaction and payment facts are aggregated independently in Phase 04;
        do not join raw fact rows directly to each other for combined totals.
     4. LATE_FEE is the column in FACT_LOAN_PAYMENT and its materialized view.
        LATE_FEES is the alias exposed by VW_DW_QTR_REGION_SUMMARY.
   ============================================================================ */

SET PAGESIZE 100
SET LINESIZE 220
SET VERIFY OFF

PROMPT ========================================================================
PROMPT Q1 - 2026 HIERARCHICAL SUMMARY: REGION > CITY > QUARTER
PROMPT Source: VW_DW_QTR_REGION_SUMMARY
PROMPT GROUPING_LEVEL: 0=detail, 1=city subtotal, 3=region subtotal, 7=grand total
PROMPT ========================================================================

SELECT
    CALENDAR_YEAR,
    REGION,
    CITY,
    QUARTER_NUMBER,
    QUARTER_LABEL,
    SUM(TRANSACTION_COUNT) AS TRANSACTION_COUNT,
    ROUND(SUM(TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT,
    SUM(PAYMENT_COUNT) AS PAYMENT_COUNT,
    ROUND(SUM(PAYMENT_AMOUNT), 2) AS PAYMENT_AMOUNT,
    ROUND(SUM(LATE_FEES), 2) AS LATE_FEES,
    GROUPING_ID(QUARTER_LABEL, CITY, REGION) AS GROUPING_LEVEL
FROM VW_DW_QTR_REGION_SUMMARY
WHERE CALENDAR_YEAR = 2026
GROUP BY GROUPING SETS
(
    (CALENDAR_YEAR, REGION, CITY, QUARTER_NUMBER, QUARTER_LABEL),
    (CALENDAR_YEAR, REGION, CITY),
    (CALENDAR_YEAR, REGION),
    (CALENDAR_YEAR)
)
ORDER BY
    GROUPING_ID(QUARTER_LABEL, CITY, REGION),
    REGION,
    CITY,
    QUARTER_NUMBER;

PROMPT ========================================================================
PROMPT Q2 - QUARTERLY TRANSACTION ACTIVITY BY BRANCH (2026)
PROMPT Branch attribution: sender branch
PROMPT ========================================================================

SELECT
    b.BRANCH_KEY,
    b.BRANCH_CODE,
    b.REGION,
    b.CITY,
    dt.CALENDAR_YEAR,
    dt.QUARTER_NUMBER,
    dt.QUARTER_LABEL,
    COUNT(*) AS TRANSACTION_COUNT,
    ROUND(SUM(f.TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT
FROM FACT_BANK_TRANSACTION f
JOIN DIM_BRANCH b
    ON f.SENDER_BRANCH_KEY = b.BRANCH_KEY
JOIN DIM_TIME dt
    ON f.TRANSACTION_DATE_KEY = dt.TIME_KEY
WHERE dt.CALENDAR_YEAR = 2026
GROUP BY
    b.BRANCH_KEY,
    b.BRANCH_CODE,
    b.REGION,
    b.CITY,
    dt.CALENDAR_YEAR,
    dt.QUARTER_NUMBER,
    dt.QUARTER_LABEL
ORDER BY
    b.BRANCH_KEY,
    dt.QUARTER_NUMBER;

PROMPT ========================================================================
PROMPT Q3 - BRANCH RANKING BY QUARTERLY TRANSACTION AMOUNT (2026)
PROMPT Ranking is calculated within each REGION and QUARTER.
PROMPT ========================================================================

WITH BRANCH_QUARTER AS
(
    SELECT
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        COUNT(*) AS TRANSACTION_COUNT,
        ROUND(SUM(f.TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT
    FROM FACT_BANK_TRANSACTION f
    JOIN DIM_BRANCH b
        ON f.SENDER_BRANCH_KEY = b.BRANCH_KEY
    JOIN DIM_TIME dt
        ON f.TRANSACTION_DATE_KEY = dt.TIME_KEY
    WHERE dt.CALENDAR_YEAR = 2026
    GROUP BY
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL
)
SELECT
    BRANCH_KEY,
    BRANCH_CODE,
    REGION,
    CITY,
    CALENDAR_YEAR,
    QUARTER_NUMBER,
    QUARTER_LABEL,
    TRANSACTION_COUNT,
    TRANSACTION_AMOUNT,
    RANK() OVER
    (
        PARTITION BY REGION, CALENDAR_YEAR, QUARTER_NUMBER
        ORDER BY TRANSACTION_AMOUNT DESC
    ) AS QUARTER_REGION_RANK
FROM BRANCH_QUARTER
ORDER BY
    REGION,
    QUARTER_NUMBER,
    QUARTER_REGION_RANK,
    BRANCH_KEY;

PROMPT ========================================================================
PROMPT Q4 - CUMULATIVE TRANSACTION AMOUNT AND COUNT BY BRANCH (2026)
PROMPT Running totals restart for each branch.
PROMPT ========================================================================

WITH BRANCH_QUARTER AS
(
    SELECT
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        COUNT(*) AS TRANSACTION_COUNT,
        ROUND(SUM(f.TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT
    FROM FACT_BANK_TRANSACTION f
    JOIN DIM_BRANCH b
        ON f.SENDER_BRANCH_KEY = b.BRANCH_KEY
    JOIN DIM_TIME dt
        ON f.TRANSACTION_DATE_KEY = dt.TIME_KEY
    WHERE dt.CALENDAR_YEAR = 2026
    GROUP BY
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL
)
SELECT
    BRANCH_KEY,
    BRANCH_CODE,
    REGION,
    CITY,
    CALENDAR_YEAR,
    QUARTER_LABEL,
    TRANSACTION_COUNT,
    TRANSACTION_AMOUNT,
    SUM(TRANSACTION_COUNT) OVER
    (
        PARTITION BY BRANCH_KEY, CALENDAR_YEAR
        ORDER BY QUARTER_NUMBER
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS CUMULATIVE_TRANSACTION_COUNT,
    ROUND
    (
        SUM(TRANSACTION_AMOUNT) OVER
        (
            PARTITION BY BRANCH_KEY, CALENDAR_YEAR
            ORDER BY QUARTER_NUMBER
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ),
        2
    ) AS CUMULATIVE_TRANSACTION_AMOUNT
FROM BRANCH_QUARTER
ORDER BY
    BRANCH_KEY,
    QUARTER_NUMBER;

PROMPT ========================================================================
PROMPT Q5 - PREVIOUS QUARTER COMPARISON AND GROWTH BY BRANCH (2026)
PROMPT Growth is change in transaction amount, not profit growth.
PROMPT ========================================================================

WITH BRANCH_QUARTER AS
(
    SELECT
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        COUNT(*) AS TRANSACTION_COUNT,
        ROUND(SUM(f.TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT
    FROM FACT_BANK_TRANSACTION f
    JOIN DIM_BRANCH b
        ON f.SENDER_BRANCH_KEY = b.BRANCH_KEY
    JOIN DIM_TIME dt
        ON f.TRANSACTION_DATE_KEY = dt.TIME_KEY
    WHERE dt.CALENDAR_YEAR = 2026
    GROUP BY
        b.BRANCH_KEY,
        b.BRANCH_CODE,
        b.REGION,
        b.CITY,
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL
),
QUARTER_COMPARISON AS
(
    SELECT
        BRANCH_KEY,
        BRANCH_CODE,
        REGION,
        CITY,
        CALENDAR_YEAR,
        QUARTER_NUMBER,
        QUARTER_LABEL,
        TRANSACTION_COUNT,
        TRANSACTION_AMOUNT,
        LAG(TRANSACTION_AMOUNT) OVER
        (
            PARTITION BY BRANCH_KEY, CALENDAR_YEAR
            ORDER BY QUARTER_NUMBER
        ) AS PREVIOUS_QUARTER_AMOUNT
    FROM BRANCH_QUARTER
)
SELECT
    BRANCH_KEY,
    BRANCH_CODE,
    REGION,
    CITY,
    CALENDAR_YEAR,
    QUARTER_LABEL,
    TRANSACTION_COUNT,
    TRANSACTION_AMOUNT,
    PREVIOUS_QUARTER_AMOUNT,
    ROUND(TRANSACTION_AMOUNT - PREVIOUS_QUARTER_AMOUNT, 2) AS AMOUNT_CHANGE,
    ROUND
    (
        ((TRANSACTION_AMOUNT - PREVIOUS_QUARTER_AMOUNT)
          / NULLIF(PREVIOUS_QUARTER_AMOUNT, 0)) * 100,
        2
    ) AS GROWTH_PERCENTAGE
FROM QUARTER_COMPARISON
ORDER BY
    BRANCH_KEY,
    QUARTER_NUMBER;

PROMPT ========================================================================
PROMPT Q6 - LOAN AND PAYMENT ACTIVITY BY PAYMENT BRANCH (2026)
PROMPT Includes loans with at least one payment in 2026.
PROMPT Loans and payments are aggregated separately to prevent row multiplication.
PROMPT ========================================================================

WITH LOAN_BRANCH AS
(
    SELECT DISTINCT
        f.BRANCH_KEY,
        f.LOAN_KEY
    FROM FACT_LOAN_PAYMENT f
    JOIN DIM_TIME dt
        ON dt.TIME_KEY = f.PAYMENT_DATE_KEY
    WHERE dt.CALENDAR_YEAR = 2026
),
LOAN_AGG AS
(
    SELECT
        lb.BRANCH_KEY,
        COUNT(*) AS LOAN_COUNT,
        SUM(dl.LOAN_AMOUNT) AS TOTAL_LOAN_AMOUNT,
        SUM(CASE WHEN dl.APPROVAL_STATUS = 'APPROVED' THEN 1 ELSE 0 END)
            AS APPROVED_LOANS,
        SUM(CASE WHEN dl.APPROVAL_STATUS = 'REJECTED' THEN 1 ELSE 0 END)
            AS REJECTED_LOANS
    FROM LOAN_BRANCH lb
    JOIN DIM_LOAN dl
        ON dl.LOAN_KEY = lb.LOAN_KEY
    GROUP BY lb.BRANCH_KEY
),
PAYMENT_AGG AS
(
    SELECT
        f.BRANCH_KEY,
        COUNT(*) AS PAYMENT_COUNT,
        SUM(CASE WHEN f.PAYMENT_STATUS = 'PAID' THEN 1 ELSE 0 END)
            AS PAID_COUNT,
        SUM(CASE WHEN f.PAYMENT_STATUS = 'LATE' THEN 1 ELSE 0 END)
            AS LATE_COUNT,
        ROUND(SUM(f.PAYMENT_AMOUNT), 2) AS TOTAL_PAYMENT_AMOUNT,
        ROUND(SUM(NVL(f.LATE_FEE, 0)), 2) AS TOTAL_LATE_FEES
    FROM FACT_LOAN_PAYMENT f
    JOIN DIM_TIME dt
        ON dt.TIME_KEY = f.PAYMENT_DATE_KEY
    WHERE dt.CALENDAR_YEAR = 2026
    GROUP BY f.BRANCH_KEY
)
SELECT
    b.BRANCH_KEY,
    b.BRANCH_CODE,
    b.REGION,
    b.CITY,
    NVL(l.LOAN_COUNT, 0) AS LOAN_COUNT,
    NVL(l.APPROVED_LOANS, 0) AS APPROVED_LOANS,
    NVL(l.REJECTED_LOANS, 0) AS REJECTED_LOANS,
    NVL(l.TOTAL_LOAN_AMOUNT, 0) AS TOTAL_LOAN_AMOUNT,
    NVL(p.PAYMENT_COUNT, 0) AS PAYMENT_COUNT,
    NVL(p.PAID_COUNT, 0) AS PAID_COUNT,
    NVL(p.LATE_COUNT, 0) AS LATE_COUNT,
    NVL(p.TOTAL_PAYMENT_AMOUNT, 0) AS TOTAL_PAYMENT_AMOUNT,
    NVL(p.TOTAL_LATE_FEES, 0) AS TOTAL_LATE_FEES
FROM DIM_BRANCH b
LEFT JOIN LOAN_AGG l
    ON l.BRANCH_KEY = b.BRANCH_KEY
LEFT JOIN PAYMENT_AGG p
    ON p.BRANCH_KEY = b.BRANCH_KEY
ORDER BY b.BRANCH_KEY;

PROMPT ========================================================================
PROMPT Q7 - INDEPENDENT RECONCILIATION OF 2026 PAYMENT ACTIVITY
PROMPT Expected: 164 payments, 19 loans, 143 PAID, 21 LATE,
PROMPT            payment amount 212606.54, late fees 1977.74.
PROMPT ========================================================================

SELECT
    COUNT(*) AS PAYMENT_COUNT,
    COUNT(DISTINCT f.LOAN_KEY) AS DISTINCT_LOAN_COUNT,
    SUM(CASE WHEN f.PAYMENT_STATUS = 'PAID' THEN 1 ELSE 0 END) AS PAID_COUNT,
    SUM(CASE WHEN f.PAYMENT_STATUS = 'LATE' THEN 1 ELSE 0 END) AS LATE_COUNT,
    ROUND(SUM(f.PAYMENT_AMOUNT), 2) AS TOTAL_PAYMENT_AMOUNT,
    ROUND(SUM(NVL(f.LATE_FEE, 0)), 2) AS TOTAL_LATE_FEES
FROM FACT_LOAN_PAYMENT f
JOIN DIM_TIME dt
    ON dt.TIME_KEY = f.PAYMENT_DATE_KEY
WHERE dt.CALENDAR_YEAR = 2026;

PROMPT ========================================================================
PROMPT PHASE 05 ANALYTICAL QUERIES COMPLETED
PROMPT ========================================================================
