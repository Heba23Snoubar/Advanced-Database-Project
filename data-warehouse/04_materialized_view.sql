-- ============================================================================
-- Advanced Database Project - Data Warehouse
-- File: data-warehouse/04_materialized_view.sql
-- Owner: Khadija (Warehouse / OLAP)
-- Implementation support: Heba (review and execution support)
-- Execution user: HOMEWORKU
-- Target: Oracle Database 11g Enterprise Edition
--
-- PURPOSE
--   Create fast-refreshable daily/branch aggregate materialized views for:
--     1) Bank transactions, grouped by transaction date, sender branch, type.
--     2) Loan payments, grouped by payment date, branch, status.
--   Then expose a normal reporting view at Region/City/Year/Quarter grain.
--
-- DESIGN REASON
--   The two fact tables have different grains. They are aggregated separately
--   before their results are combined. The MVs aggregate only their own fact
--   table; DIM_TIME and DIM_BRANCH are joined in a normal view. This avoids
--   fact-to-fact row multiplication and avoids dimension-table MV logs.
--
-- DEPENDENCIES
--   - Run 02_fact_dimensions.sql successfully as HOMEWORKU.
--   - Run 03_partitioning.sql successfully; FACT_BANK_TRANSACTION must be
--     partitioned and contain the 450 reconciled rows.
--   - FACT_LOAN_PAYMENT must contain 253 reconciled rows.
--   - CREATE MATERIALIZED VIEW and CREATE MATERIALIZED VIEW LOG privileges.
--   - The Oracle Partitioning licensing/authorization decision is separate
--     from technical availability and must be confirmed by the institution.
--
-- EXECUTION
--   Run once as HOMEWORKU with F5 (Run Script), before 05_analytical_queries.sql.
--
-- RE-RUN SAFETY
--   This is a one-time setup script. It refuses to run if either MV, either
--   MV log, or either reporting view already exists. Do not rerun 02/03 after
--   creating these MVs without dropping dependent views, MVs and logs first.
--
-- FAST REFRESH PROOF
--   REFRESH FAST is specified in each CREATE MATERIALIZED VIEW statement.
--   Oracle validates fast-refresh eligibility during creation. A controlled
--   insert + FAST refresh + delete + FAST refresh test is then performed for
--   each MV. Test rows use source IDs 9999999999 and are deleted before exit.
--   If a test fails, the exception handler removes the test row and attempts
--   COMPLETE refresh to restore the MV to a consistent state before re-raising.
-- ============================================================================

SET DEFINE OFF;
SET SERVEROUTPUT ON;
WHENEVER SQLERROR EXIT SQL.SQLCODE

PROMPT ============================================================
PROMPT 04_materialized_view.sql - Fast Refresh aggregate MVs
PROMPT Expected connection: HOMEWORKU
PROMPT ============================================================

-- ---------------------------------------------------------------------------
-- 0. Preflight: read-only checks and duplicate-object protection.
-- ---------------------------------------------------------------------------
DECLARE
    v_user           VARCHAR2(30) := USER;
    v_partitioned    VARCHAR2(3);
    v_fact_trx_rows  NUMBER;
    v_fact_pay_rows  NUMBER;
    v_object_count   NUMBER;
BEGIN
    IF v_user <> 'HOMEWORKU' THEN
        RAISE_APPLICATION_ERROR(-20400,
            'Wrong schema. Connect as HOMEWORKU before running this file.');
    END IF;

    SELECT PARTITIONED
      INTO v_partitioned
      FROM USER_TABLES
     WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION';

    IF v_partitioned <> 'YES' THEN
        RAISE_APPLICATION_ERROR(-20401,
            'FACT_BANK_TRANSACTION is not partitioned. Complete 03_partitioning.sql first.');
    END IF;

    SELECT COUNT(*) INTO v_fact_trx_rows FROM FACT_BANK_TRANSACTION;
    SELECT COUNT(*) INTO v_fact_pay_rows FROM FACT_LOAN_PAYMENT;

    IF v_fact_trx_rows <> 450 OR v_fact_pay_rows <> 253 THEN
        RAISE_APPLICATION_ERROR(-20402,
            'Unexpected fact row counts. Expected 450 transactions and 253 payments.');
    END IF;

    SELECT COUNT(*)
      INTO v_object_count
      FROM USER_MVIEWS
     WHERE MVIEW_NAME IN (
         'MV_DW_TRX_DAILY_BRANCH',
         'MV_DW_PAY_DAILY_BRANCH'
     );

    IF v_object_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20403,
            'A target materialized view already exists. Inspect current state; do not rerun.');
    END IF;

    SELECT COUNT(*)
      INTO v_object_count
      FROM USER_MVIEW_LOGS
     WHERE MASTER IN (
         'FACT_BANK_TRANSACTION',
         'FACT_LOAN_PAYMENT'
     );

    IF v_object_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20404,
            'A materialized view log already exists on a target fact table. Inspect before proceeding.');
    END IF;

    SELECT COUNT(*)
      INTO v_object_count
      FROM USER_VIEWS
     WHERE VIEW_NAME IN (
         'VW_DW_QTR_REGION_SUMMARY',
         'VW_DW_QTR_REGION_TOTAL'
     );

    IF v_object_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20405,
            'A target reporting view already exists. Inspect current state; do not rerun.');
    END IF;


    DBMS_OUTPUT.PUT_LINE('Preflight passed. Schema: ' || v_user);
    DBMS_OUTPUT.PUT_LINE('FACT_BANK_TRANSACTION rows: ' || v_fact_trx_rows);
    DBMS_OUTPUT.PUT_LINE('FACT_LOAN_PAYMENT rows: ' || v_fact_pay_rows);
    DBMS_OUTPUT.PUT_LINE('Partitioned transaction fact confirmed.');
END;
/

-- ---------------------------------------------------------------------------
-- 1. Materialized view logs.
--    ROWID + SEQUENCE + INCLUDING NEW VALUES are used for aggregate fast
--    refresh. Include all fact columns referenced by each MV definition.
-- ---------------------------------------------------------------------------
CREATE MATERIALIZED VIEW LOG ON FACT_BANK_TRANSACTION
WITH SEQUENCE, ROWID
(
    TRANSACTION_DATE_KEY,
    SENDER_BRANCH_KEY,
    TRANSACTION_TYPE,
    TRANSACTION_AMOUNT
)
INCLUDING NEW VALUES;

PROMPT Transaction fact materialized view log created.

CREATE MATERIALIZED VIEW LOG ON FACT_LOAN_PAYMENT
WITH SEQUENCE, ROWID
(
    PAYMENT_DATE_KEY,
    BRANCH_KEY,
    PAYMENT_STATUS,
    PAYMENT_AMOUNT,
    LATE_FEE
)
INCLUDING NEW VALUES;

PROMPT Loan-payment fact materialized view log created.

-- ---------------------------------------------------------------------------
-- 2. Transaction aggregate MV.
--    Grain: one row per transaction date + sender branch + transaction type.
--    COUNT(*) and COUNT(TRANSACTION_AMOUNT) support aggregate fast refresh.
-- ---------------------------------------------------------------------------
CREATE MATERIALIZED VIEW MV_DW_TRX_DAILY_BRANCH
BUILD IMMEDIATE
REFRESH FAST ON DEMAND
AS
SELECT
    TRANSACTION_DATE_KEY,
    SENDER_BRANCH_KEY,
    TRANSACTION_TYPE,
    COUNT(*) AS TRANSACTION_COUNT,
    SUM(TRANSACTION_AMOUNT) AS TRANSACTION_AMOUNT,
    COUNT(TRANSACTION_AMOUNT) AS AMOUNT_COUNT
FROM FACT_BANK_TRANSACTION
GROUP BY
    TRANSACTION_DATE_KEY,
    SENDER_BRANCH_KEY,
    TRANSACTION_TYPE;

PROMPT MV_DW_TRX_DAILY_BRANCH created with REFRESH FAST ON DEMAND.

-- ---------------------------------------------------------------------------
-- 3. Loan-payment aggregate MV.
--    Grain: one row per payment date + branch + payment status.
--    COUNT(*) is required; COUNT(measure) accompanies each SUM(measure).
-- ---------------------------------------------------------------------------
CREATE MATERIALIZED VIEW MV_DW_PAY_DAILY_BRANCH
BUILD IMMEDIATE
REFRESH FAST ON DEMAND
AS
SELECT
    PAYMENT_DATE_KEY,
    BRANCH_KEY,
    PAYMENT_STATUS,
    COUNT(*) AS PAYMENT_COUNT,
    SUM(PAYMENT_AMOUNT) AS PAYMENT_AMOUNT,
    COUNT(PAYMENT_AMOUNT) AS PAYMENT_AMOUNT_COUNT,
    SUM(LATE_FEE) AS LATE_FEES,
    COUNT(LATE_FEE) AS LATE_FEE_COUNT
FROM FACT_LOAN_PAYMENT
GROUP BY
    PAYMENT_DATE_KEY,
    BRANCH_KEY,
    PAYMENT_STATUS;

PROMPT MV_DW_PAY_DAILY_BRANCH created with REFRESH FAST ON DEMAND.

-- Supporting indexes for reporting-view joins and grouping.
CREATE INDEX IX_MV_DW_TRX_DATE_BRANCH
    ON MV_DW_TRX_DAILY_BRANCH (TRANSACTION_DATE_KEY, SENDER_BRANCH_KEY);

CREATE INDEX IX_MV_DW_PAY_DATE_BRANCH
    ON MV_DW_PAY_DAILY_BRANCH (PAYMENT_DATE_KEY, BRANCH_KEY);

-- ---------------------------------------------------------------------------
-- 4. Reporting view at Region/City/Year/Quarter grain.
--    Each MV is aggregated independently before FULL OUTER JOIN.
--    Payment time uses PAYMENT_DATE_KEY (actual payment date), not DUE_DATE.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW VW_DW_QTR_REGION_SUMMARY AS
WITH TRX_AGG AS (
    SELECT
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        db.REGION,
        db.CITY,
        SUM(m.TRANSACTION_COUNT) AS TRANSACTION_COUNT,
        SUM(m.TRANSACTION_AMOUNT) AS TRANSACTION_AMOUNT
    FROM MV_DW_TRX_DAILY_BRANCH m
    JOIN DIM_TIME dt
      ON dt.TIME_KEY = m.TRANSACTION_DATE_KEY
    JOIN DIM_BRANCH db
      ON db.BRANCH_KEY = m.SENDER_BRANCH_KEY
    GROUP BY
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        db.REGION,
        db.CITY
),
PAY_AGG AS (
    SELECT
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        db.REGION,
        db.CITY,
        SUM(m.PAYMENT_COUNT) AS PAYMENT_COUNT,
        SUM(m.PAYMENT_AMOUNT) AS PAYMENT_AMOUNT,
        SUM(NVL(m.LATE_FEES, 0)) AS LATE_FEES,
        SUM(CASE
                WHEN m.PAYMENT_STATUS = 'LATE' THEN m.PAYMENT_COUNT
                ELSE 0
            END) AS LATE_PAYMENT_COUNT
    FROM MV_DW_PAY_DAILY_BRANCH m
    JOIN DIM_TIME dt
      ON dt.TIME_KEY = m.PAYMENT_DATE_KEY
    JOIN DIM_BRANCH db
      ON db.BRANCH_KEY = m.BRANCH_KEY
    GROUP BY
        dt.CALENDAR_YEAR,
        dt.QUARTER_NUMBER,
        dt.QUARTER_LABEL,
        db.REGION,
        db.CITY
)
SELECT
    NVL(t.CALENDAR_YEAR, p.CALENDAR_YEAR) AS CALENDAR_YEAR,
    NVL(t.QUARTER_NUMBER, p.QUARTER_NUMBER) AS QUARTER_NUMBER,
    NVL(t.QUARTER_LABEL, p.QUARTER_LABEL) AS QUARTER_LABEL,
    NVL(t.REGION, p.REGION) AS REGION,
    NVL(t.CITY, p.CITY) AS CITY,
    NVL(t.TRANSACTION_COUNT, 0) AS TRANSACTION_COUNT,
    NVL(t.TRANSACTION_AMOUNT, 0) AS TRANSACTION_AMOUNT,
    NVL(p.PAYMENT_COUNT, 0) AS PAYMENT_COUNT,
    NVL(p.PAYMENT_AMOUNT, 0) AS PAYMENT_AMOUNT,
    NVL(p.LATE_FEES, 0) AS LATE_FEES,
    NVL(p.LATE_PAYMENT_COUNT, 0) AS LATE_PAYMENT_COUNT
FROM TRX_AGG t
FULL OUTER JOIN PAY_AGG p
  ON p.CALENDAR_YEAR = t.CALENDAR_YEAR
 AND p.QUARTER_NUMBER = t.QUARTER_NUMBER
 AND p.REGION = t.REGION
 AND p.CITY = t.CITY;

PROMPT VW_DW_QTR_REGION_SUMMARY created.

-- Region-only rollup view, built from the Region/City detail view.
CREATE OR REPLACE VIEW VW_DW_QTR_REGION_TOTAL AS
SELECT
    CALENDAR_YEAR,
    QUARTER_NUMBER,
    QUARTER_LABEL,
    REGION,
    SUM(TRANSACTION_COUNT) AS TRANSACTION_COUNT,
    SUM(TRANSACTION_AMOUNT) AS TRANSACTION_AMOUNT,
    SUM(PAYMENT_COUNT) AS PAYMENT_COUNT,
    SUM(PAYMENT_AMOUNT) AS PAYMENT_AMOUNT,
    SUM(LATE_FEES) AS LATE_FEES,
    SUM(LATE_PAYMENT_COUNT) AS LATE_PAYMENT_COUNT
FROM VW_DW_QTR_REGION_SUMMARY
GROUP BY
    CALENDAR_YEAR,
    QUARTER_NUMBER,
    QUARTER_LABEL,
    REGION;

PROMPT VW_DW_QTR_REGION_TOTAL created.

-- ---------------------------------------------------------------------------
-- 5. Initial reconciliation of the materialized views/reporting view.
-- ---------------------------------------------------------------------------
DECLARE
    v_trx_rows  NUMBER;
    v_trx_amt   NUMBER;
    v_pay_rows  NUMBER;
    v_pay_amt   NUMBER;
    v_late_fees NUMBER;
BEGIN
    SELECT NVL(SUM(TRANSACTION_COUNT), 0),
           NVL(SUM(TRANSACTION_AMOUNT), 0)
      INTO v_trx_rows, v_trx_amt
      FROM VW_DW_QTR_REGION_SUMMARY;

    SELECT NVL(SUM(PAYMENT_COUNT), 0),
           NVL(SUM(PAYMENT_AMOUNT), 0),
           NVL(SUM(LATE_FEES), 0)
      INTO v_pay_rows, v_pay_amt, v_late_fees
      FROM VW_DW_QTR_REGION_SUMMARY;

    DBMS_OUTPUT.PUT_LINE('Reporting transaction rows: ' || v_trx_rows);
    DBMS_OUTPUT.PUT_LINE('Reporting transaction amount: ' ||
        TO_CHAR(v_trx_amt, 'FM999999999999990D00'));
    DBMS_OUTPUT.PUT_LINE('Reporting payment rows: ' || v_pay_rows);
    DBMS_OUTPUT.PUT_LINE('Reporting payment amount: ' ||
        TO_CHAR(v_pay_amt, 'FM999999999999990D00'));
    DBMS_OUTPUT.PUT_LINE('Reporting late fees: ' ||
        TO_CHAR(v_late_fees, 'FM999999999999990D00'));

    IF v_trx_rows <> 450 OR ABS(v_trx_amt - 340758.45) > 0.005
       OR v_pay_rows <> 253 OR ABS(v_pay_amt - 298646.24) > 0.005
       OR ABS(v_late_fees - 2362.31) > 0.005 THEN
        RAISE_APPLICATION_ERROR(-20410,
            'Reporting-view reconciliation failed. Compare MV results with the validated fact totals.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Initial MV/reporting-view reconciliation PASSED.');
END;
/

-- ---------------------------------------------------------------------------
-- 6. Actual FAST REFRESH test for the transaction MV.
--    A temporary test row is inserted, checked after FAST refresh, deleted,
--    and checked again after FAST refresh. Permanent fact totals are restored.
-- ---------------------------------------------------------------------------
DECLARE
    c_test_id       CONSTANT NUMBER := 9999999999;
    c_test_amount   CONSTANT NUMBER := 1.23;
    v_date_key      NUMBER(8);
    v_account_key   NUMBER(10);
    v_branch_key    NUMBER(10);
    v_before_count  NUMBER;
    v_before_amount NUMBER(15,2);
    v_after_count   NUMBER;
    v_after_amount  NUMBER(15,2);
BEGIN
    SELECT COUNT(*) INTO v_after_count
      FROM FACT_BANK_TRANSACTION
     WHERE SOURCE_TRANSACTION_ID = c_test_id;
    IF v_after_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20411,
            'Transaction refresh-test ID already exists. Choose another test ID.');
    END IF;

    SELECT TRANSACTION_DATE_KEY, SENDER_ACCOUNT_KEY, SENDER_BRANCH_KEY
      INTO v_date_key, v_account_key, v_branch_key
      FROM FACT_BANK_TRANSACTION
     WHERE TRANSACTION_TYPE = 'DEPOSIT'
       AND ROWNUM = 1;

    SELECT TRANSACTION_COUNT, TRANSACTION_AMOUNT
      INTO v_before_count, v_before_amount
      FROM MV_DW_TRX_DAILY_BRANCH
     WHERE TRANSACTION_DATE_KEY = v_date_key
       AND SENDER_BRANCH_KEY = v_branch_key
       AND TRANSACTION_TYPE = 'DEPOSIT';

    INSERT INTO FACT_BANK_TRANSACTION (
        SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
        SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
        SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
        EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
        TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
    ) VALUES (
        c_test_id, v_date_key,
        v_account_key, NULL,
        v_branch_key, NULL,
        NULL, 'DEPOSIT',
        c_test_amount, 1, 'N'
    );
    COMMIT;

    DBMS_MVIEW.REFRESH('MV_DW_TRX_DAILY_BRANCH', 'F');

    SELECT TRANSACTION_COUNT, TRANSACTION_AMOUNT
      INTO v_after_count, v_after_amount
      FROM MV_DW_TRX_DAILY_BRANCH
     WHERE TRANSACTION_DATE_KEY = v_date_key
       AND SENDER_BRANCH_KEY = v_branch_key
       AND TRANSACTION_TYPE = 'DEPOSIT';

    IF v_after_count <> v_before_count + 1
       OR ABS(v_after_amount - (v_before_amount + c_test_amount)) > 0.005 THEN
        RAISE_APPLICATION_ERROR(-20412,
            'Transaction MV did not reflect the inserted test row after FAST refresh.');
    END IF;

    DELETE FROM FACT_BANK_TRANSACTION
     WHERE SOURCE_TRANSACTION_ID = c_test_id;
    COMMIT;

    DBMS_MVIEW.REFRESH('MV_DW_TRX_DAILY_BRANCH', 'F');

    SELECT TRANSACTION_COUNT, TRANSACTION_AMOUNT
      INTO v_after_count, v_after_amount
      FROM MV_DW_TRX_DAILY_BRANCH
     WHERE TRANSACTION_DATE_KEY = v_date_key
       AND SENDER_BRANCH_KEY = v_branch_key
       AND TRANSACTION_TYPE = 'DEPOSIT';

    IF v_after_count <> v_before_count
       OR ABS(v_after_amount - v_before_amount) > 0.005 THEN
        RAISE_APPLICATION_ERROR(-20413,
            'Transaction MV did not return to baseline after FAST refresh of delete.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Transaction MV FAST refresh INSERT/DELETE test PASSED.');
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DELETE FROM FACT_BANK_TRANSACTION
         WHERE SOURCE_TRANSACTION_ID = c_test_id;
        COMMIT;
        BEGIN
            DBMS_MVIEW.REFRESH('MV_DW_TRX_DAILY_BRANCH', 'C');
            DBMS_OUTPUT.PUT_LINE('Transaction MV restored with COMPLETE refresh after test failure.');
        EXCEPTION
            WHEN OTHERS THEN
                DBMS_OUTPUT.PUT_LINE('WARNING: automatic COMPLETE refresh failed; inspect transaction test row and MV staleness.');
        END;
        RAISE;
END;
/

-- ---------------------------------------------------------------------------
-- 7. Actual FAST REFRESH test for the loan-payment MV.
--    The temporary payment row is removed before the script completes.
-- ---------------------------------------------------------------------------
DECLARE
    c_test_id       CONSTANT NUMBER := 9999999999;
    c_test_amount   CONSTANT NUMBER := 1.23;
    v_date_key      NUMBER(8);
    v_due_key       NUMBER(8);
    v_loan_key      NUMBER(10);
    v_customer_key  NUMBER(10);
    v_account_key   NUMBER(10);
    v_branch_key    NUMBER(10);
    v_before_count  NUMBER;
    v_before_amount NUMBER(15,2);
    v_before_fees   NUMBER(15,2);
    v_after_count   NUMBER;
    v_after_amount  NUMBER(15,2);
    v_after_fees    NUMBER(15,2);
BEGIN
    SELECT COUNT(*) INTO v_after_count
      FROM FACT_LOAN_PAYMENT
     WHERE SOURCE_PAYMENT_ID = c_test_id;
    IF v_after_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20414,
            'Payment refresh-test ID already exists. Choose another test ID.');
    END IF;

    SELECT PAYMENT_DATE_KEY, DUE_DATE_KEY, LOAN_KEY,
           CUSTOMER_KEY, ACCOUNT_KEY, BRANCH_KEY
      INTO v_date_key, v_due_key, v_loan_key,
           v_customer_key, v_account_key, v_branch_key
      FROM FACT_LOAN_PAYMENT
     WHERE PAYMENT_STATUS = 'PAID'
       AND ROWNUM = 1;

    SELECT PAYMENT_COUNT, PAYMENT_AMOUNT, NVL(LATE_FEES, 0)
      INTO v_before_count, v_before_amount, v_before_fees
      FROM MV_DW_PAY_DAILY_BRANCH
     WHERE PAYMENT_DATE_KEY = v_date_key
       AND BRANCH_KEY = v_branch_key
       AND PAYMENT_STATUS = 'PAID';

    INSERT INTO FACT_LOAN_PAYMENT (
        SOURCE_PAYMENT_ID, PAYMENT_DATE_KEY, DUE_DATE_KEY,
        LOAN_KEY, CUSTOMER_KEY, ACCOUNT_KEY, BRANCH_KEY,
        PAYMENT_STATUS, PAYMENT_AMOUNT, LATE_FEE,
        REMAINING_BALANCE, PAYMENT_COUNT, DAYS_LATE
    ) VALUES (
        c_test_id, v_date_key, v_due_key,
        v_loan_key, v_customer_key, v_account_key, v_branch_key,
        'PAID', c_test_amount, NULL,
        0, 1, 0
    );
    COMMIT;

    DBMS_MVIEW.REFRESH('MV_DW_PAY_DAILY_BRANCH', 'F');

    SELECT PAYMENT_COUNT, PAYMENT_AMOUNT, NVL(LATE_FEES, 0)
      INTO v_after_count, v_after_amount, v_after_fees
      FROM MV_DW_PAY_DAILY_BRANCH
     WHERE PAYMENT_DATE_KEY = v_date_key
       AND BRANCH_KEY = v_branch_key
       AND PAYMENT_STATUS = 'PAID';

    IF v_after_count <> v_before_count + 1
       OR ABS(v_after_amount - (v_before_amount + c_test_amount)) > 0.005
       OR ABS(v_after_fees - v_before_fees) > 0.005 THEN
        RAISE_APPLICATION_ERROR(-20415,
            'Payment MV did not reflect the inserted test row after FAST refresh.');
    END IF;

    DELETE FROM FACT_LOAN_PAYMENT
     WHERE SOURCE_PAYMENT_ID = c_test_id;
    COMMIT;

    DBMS_MVIEW.REFRESH('MV_DW_PAY_DAILY_BRANCH', 'F');

    SELECT PAYMENT_COUNT, PAYMENT_AMOUNT, NVL(LATE_FEES, 0)
      INTO v_after_count, v_after_amount, v_after_fees
      FROM MV_DW_PAY_DAILY_BRANCH
     WHERE PAYMENT_DATE_KEY = v_date_key
       AND BRANCH_KEY = v_branch_key
       AND PAYMENT_STATUS = 'PAID';

    IF v_after_count <> v_before_count
       OR ABS(v_after_amount - v_before_amount) > 0.005
       OR ABS(v_after_fees - v_before_fees) > 0.005 THEN
        RAISE_APPLICATION_ERROR(-20416,
            'Payment MV did not return to baseline after FAST refresh of delete.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Loan-payment MV FAST refresh INSERT/DELETE test PASSED.');
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DELETE FROM FACT_LOAN_PAYMENT
         WHERE SOURCE_PAYMENT_ID = c_test_id;
        COMMIT;
        BEGIN
            DBMS_MVIEW.REFRESH('MV_DW_PAY_DAILY_BRANCH', 'C');
            DBMS_OUTPUT.PUT_LINE('Payment MV restored with COMPLETE refresh after test failure.');
        EXCEPTION
            WHEN OTHERS THEN
                DBMS_OUTPUT.PUT_LINE('WARNING: automatic COMPLETE refresh failed; inspect payment test row and MV staleness.');
        END;
        RAISE;
END;
/

-- ---------------------------------------------------------------------------
-- 8. Final metadata and reconciliation queries.
--    Keep each SELECT as a separate statement for reliable SQL Developer output.
-- ---------------------------------------------------------------------------
PROMPT ---------------- Materialized view metadata ----------------
SELECT MVIEW_NAME, REFRESH_METHOD, REFRESH_MODE,
       LAST_REFRESH_TYPE, STALENESS
FROM USER_MVIEWS
WHERE MVIEW_NAME IN (
    'MV_DW_TRX_DAILY_BRANCH',
    'MV_DW_PAY_DAILY_BRANCH'
)
ORDER BY MVIEW_NAME;

PROMPT ---------------- Transaction MV totals ----------------
SELECT SUM(TRANSACTION_COUNT) AS TRANSACTION_ROWS,
       ROUND(SUM(TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT
FROM MV_DW_TRX_DAILY_BRANCH;

PROMPT ---------------- Payment MV totals ----------------
SELECT SUM(PAYMENT_COUNT) AS PAYMENT_ROWS,
       ROUND(SUM(PAYMENT_AMOUNT), 2) AS PAYMENT_AMOUNT,
       ROUND(SUM(NVL(LATE_FEES, 0)), 2) AS LATE_FEES
FROM MV_DW_PAY_DAILY_BRANCH;

PROMPT ---------------- Quarterly region summary sample ----------------
SELECT CALENDAR_YEAR, QUARTER_LABEL, REGION,
       SUM(TRANSACTION_COUNT) AS TRANSACTION_COUNT,
       ROUND(SUM(TRANSACTION_AMOUNT), 2) AS TRANSACTION_AMOUNT,
       SUM(PAYMENT_COUNT) AS PAYMENT_COUNT,
       ROUND(SUM(PAYMENT_AMOUNT), 2) AS PAYMENT_AMOUNT,
       ROUND(SUM(LATE_FEES), 2) AS LATE_FEES
FROM VW_DW_QTR_REGION_SUMMARY
GROUP BY CALENDAR_YEAR, QUARTER_NUMBER, QUARTER_LABEL, REGION
ORDER BY CALENDAR_YEAR, QUARTER_NUMBER, REGION;

PROMPT ============================================================
PROMPT 04_materialized_view.sql completed.
PROMPT Expected totals: 450 transactions / 340758.45; 253 payments / 298646.24; late fees 2362.31.
PROMPT Both FAST refresh INSERT/DELETE tests must report PASSED.
PROMPT Keep the execution log for the final report.
PROMPT ============================================================
