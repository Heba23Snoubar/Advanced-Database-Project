
-- =====================================================================
-- File: 26_weka_arff_preparation.sql
-- Project: Advanced Database Project 2026-2027
-- Purpose: Prepare loan default classification dataset for Weka.
-- Database: Oracle 11g
-- Execute as: HOMEWORKU
--
-- Output:
-- One record per loan, with the following attributes:
-- Age_Group, Account_Type, Card_Ownership, Income_Level, Loan_Default
--
-- Target definition:
-- A loan is classified as Yes if at least one payment is LATE
-- or has a positive Late_Fee. Otherwise it is classified as No.
--
-- Notes:
-- Income_Level is derived from average monthly deposits.
-- No changes are made to the original database tables.
-- =====================================================================

SET DEFINE OFF;
SET PAGESIZE 50000;
SET LINESIZE 200;
SET TRIMSPOOL ON;
SET TAB OFF;

-- ---------------------------------------------------------------------
-- 1. Prepare one primary account type per customer.
--    The account with the highest ownership share is selected.
-- ---------------------------------------------------------------------

WITH PRIMARY_ACCOUNT AS (
    SELECT CUSTOMER_ID, ACCOUNT_TYPE
    FROM (
        SELECT
            CA.CUSTOMER_ID,
            A.ACCOUNT_TYPE,
            ROW_NUMBER() OVER (
                PARTITION BY CA.CUSTOMER_ID
                ORDER BY CA.OWNERSHIP_SHARE DESC, A.ACCOUNT_ID
            ) AS RN
        FROM CUSTOMER_ACCOUNT CA
        JOIN ACCOUNT A
            ON A.ACCOUNT_ID = CA.ACCOUNT_ID
    )
    WHERE RN = 1
),

-- ---------------------------------------------------------------------
-- 2. Calculate monthly deposits for each customer.
--    DEPOSIT transactions are linked through CUSTOMER_ACCOUNT.
-- ---------------------------------------------------------------------

MONTHLY_DEPOSITS AS (
    SELECT
        CA.CUSTOMER_ID,
        TRUNC(BT.TRANSACTION_DATE, 'MM') AS DEPOSIT_MONTH,
        SUM(BT.AMOUNT) AS MONTHLY_TOTAL
    FROM BANK_TRANSACTION BT
    JOIN CUSTOMER_ACCOUNT CA
        ON CA.ACCOUNT_ID = BT.SENDER_ACCOUNT_ID
    WHERE BT.TRANSACTION_TYPE = 'DEPOSIT'
    GROUP BY
        CA.CUSTOMER_ID,
        TRUNC(BT.TRANSACTION_DATE, 'MM')
),

-- ---------------------------------------------------------------------
-- 3. Calculate average monthly deposits per customer.
-- ---------------------------------------------------------------------

CUSTOMER_INCOME AS (
    SELECT
        CUSTOMER_ID,
        AVG(MONTHLY_TOTAL) AS AVG_MONTHLY_DEPOSITS
    FROM MONTHLY_DEPOSITS
    GROUP BY CUSTOMER_ID
),

-- ---------------------------------------------------------------------
-- 4. Divide customers into three income levels using NTILE.
--    Customers without recorded deposits are assigned LOW.
-- ---------------------------------------------------------------------

INCOME_RANKING AS (
    SELECT
        CUSTOMER_ID,
        NTILE(3) OVER (
            ORDER BY AVG_MONTHLY_DEPOSITS
        ) AS INCOME_BUCKET
    FROM CUSTOMER_INCOME
),

CUSTOMER_FEATURES AS (
    SELECT
        C.CUSTOMER_ID,

        CASE
            WHEN FLOOR(MONTHS_BETWEEN(
                DATE '2026-12-31',
                C.DATE_OF_BIRTH
            ) / 12) <= 30 THEN '18-30'
            WHEN FLOOR(MONTHS_BETWEEN(
                DATE '2026-12-31',
                C.DATE_OF_BIRTH
            ) / 12) <= 45 THEN '31-45'
            WHEN FLOOR(MONTHS_BETWEEN(
                DATE '2026-12-31',
                C.DATE_OF_BIRTH
            ) / 12) <= 60 THEN '46-60'
            ELSE '60+'
        END AS AGE_GROUP,

        NVL(PA.ACCOUNT_TYPE, 'SAVINGS') AS ACCOUNT_TYPE,

        CASE
            WHEN EXISTS (
                SELECT 1
                FROM CARD CD
                WHERE CD.CUSTOMER_ID = C.CUSTOMER_ID
                  AND CD.CARD_TYPE = 'CREDIT'
            ) THEN 'Yes'
            ELSE 'No'
        END AS CARD_OWNERSHIP,

        CASE
            WHEN IR.INCOME_BUCKET = 1 THEN 'LOW'
            WHEN IR.INCOME_BUCKET = 2 THEN 'MEDIUM'
            WHEN IR.INCOME_BUCKET = 3 THEN 'HIGH'
            ELSE 'LOW'
        END AS INCOME_LEVEL

    FROM CUSTOMER C
    LEFT JOIN PRIMARY_ACCOUNT PA
        ON PA.CUSTOMER_ID = C.CUSTOMER_ID
    LEFT JOIN INCOME_RANKING IR
        ON IR.CUSTOMER_ID = C.CUSTOMER_ID
),

-- ---------------------------------------------------------------------
-- 5. Determine the default status for each loan.
-- ---------------------------------------------------------------------

LOAN_TARGET AS (
    SELECT
        L.LOAN_ID,
        L.CUSTOMER_ID,
        CASE
            WHEN MAX(
                CASE
                    WHEN LP.PAYMENT_STATUS = 'LATE'
                         OR NVL(LP.LATE_FEE, 0) > 0
                    THEN 1
                    ELSE 0
                END
            ) = 1 THEN 'Yes'
            ELSE 'No'
        END AS LOAN_DEFAULT
    FROM LOAN L
    LEFT JOIN LOAN_PAYMENT LP
        ON LP.LOAN_ID = L.LOAN_ID
    WHERE L.APPROVAL_STATUS = 'APPROVED'
    GROUP BY
        L.LOAN_ID,
        L.CUSTOMER_ID
)

-- ---------------------------------------------------------------------
-- 6. Final dataset.
--    Loan_ID is included only for traceability during preparation.
--    Do not use Loan_ID as a predictive attribute in Weka.
-- ---------------------------------------------------------------------

SELECT
    LT.LOAN_ID,
    CF.AGE_GROUP,
    CF.ACCOUNT_TYPE,
    CF.CARD_OWNERSHIP,
    CF.INCOME_LEVEL,
    LT.LOAN_DEFAULT
FROM LOAN_TARGET LT
JOIN CUSTOMER_FEATURES CF
    ON CF.CUSTOMER_ID = LT.CUSTOMER_ID
ORDER BY LT.LOAN_ID;

-- ---------------------------------------------------------------------
-- End of file
-- ---------------------------------------------------------------------
