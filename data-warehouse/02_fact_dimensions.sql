-- ============================================================================
-- Advanced Database Project - Data Warehouse
-- File: data-warehouse/02_fact_dimensions.sql
-- Owner: Khadija (Warehouse / OLAP)
-- Implementation support: Heba (review and execution support)
-- Execution user: HOMEWORKU
-- Target: Oracle Database 11g Enterprise Edition
--
-- PURPOSE
--   1. Create the first Data Warehouse dimensions, bridge and two fact tables.
--   2. Stage source rows from the operational HOMEWORKU schema.
--   3. Register the known audit demonstration transaction from plsql/05_audit.sql.
--   4. Load dimensions first, then facts, and reconcile Warehouse totals to source.
--
-- DEPENDENCIES
--   - Run oracle/06_schema.sql successfully as HOMEWORKU.
--   - Run plsql/05_audit.sql as HOMEWORKU (the script adds its audit demo row).
--   - Source tables and their current columns must match docs/data_dictionary.md.
--   - The HOMEWORKU user must have CREATE TABLE and CREATE SEQUENCE privileges
--     and sufficient quota in its default tablespace.
--
-- EXECUTION ORDER
--   1) Run this file with F5 (Run Script) as HOMEWORKU.
--   2) Run 03_partitioning.sql only after this file succeeds.
--   3) Then run 04_materialized_view.sql and 05_analytical_queries.sql.
--
-- RE-RUN SAFETY
--   This is a CONTROLLED FULL REBUILD of objects whose names start with the
--   DW/FACT/DIM/STG names listed below. It drops and recreates ONLY those
--   Warehouse objects. It NEVER drops or changes operational source tables.
--   Run it before creating dependent Materialized Views. If 04 has already
--   created MVs, drop those MVs first before rebuilding these base tables.
--
-- IMPORTANT DATA RULES
--   - One FACT_BANK_TRANSACTION row per included BANK_TRANSACTION source row.
--   - One FACT_LOAN_PAYMENT row per LOAN_PAYMENT source row.
--   - Transaction amounts remain positive; type is stored separately.
--   - Default transaction branch = sender account's branch.
--   - Receiver branch is a separate role for transfer-flow analysis only.
--   - Customer/account M:N is represented by BRIDGE_ACCOUNT_CUSTOMER.
--   - Account balance, customer birth dates/names/contact details, card number,
--     CVV, IBAN and external account number are deliberately NOT copied.
--   - DIM_TIME uses the documented YYYYMMDD date key. Other dimensions use
--     sequence-generated surrogate keys.
--
-- AUDIT DATA NOTE
--   plsql/05_audit.sql explicitly updates ACCOUNT 1001 (including setting its
--   Account_Type to CURRENT) and inserts a DEPOSIT of 100 with description
--   'Audit demo deposit'. The demo transaction is registered in
--   DW_ETL_EXCLUSION and excluded from the business transaction fact.
--   DIM_ACCOUNT reflects the current Account_Type after the audit demonstration;
--   Balance is not copied. Confirm with the team if this demonstration mutation
--   should be reversed in the operational source before analytical use.
-- ============================================================================

SET DEFINE OFF;
SET SERVEROUTPUT ON;

PROMPT ============================================================
PROMPT 02_fact_dimensions.sql - Data Warehouse build
PROMPT Expected connection: HOMEWORKU
PROMPT ============================================================

-- ---------------------------------------------------------------------------
-- 0. Preflight: prevent accidental execution as SYSTEM or another user.
-- ---------------------------------------------------------------------------
DECLARE
    v_missing NUMBER;
BEGIN
    IF USER <> 'HOMEWORKU' THEN
        RAISE_APPLICATION_ERROR(-20001,
            'Wrong schema. Connect as HOMEWORKU before running this file.');
    END IF;

    SELECT COUNT(*)
      INTO v_missing
      FROM (
            SELECT 'BRANCH' table_name FROM DUAL UNION ALL
            SELECT 'ACCOUNT' FROM DUAL UNION ALL
            SELECT 'CUSTOMER' FROM DUAL UNION ALL
            SELECT 'CUSTOMER_ACCOUNT' FROM DUAL UNION ALL
            SELECT 'EXTERNAL_CUSTOMER' FROM DUAL UNION ALL
            SELECT 'CARD' FROM DUAL UNION ALL
            SELECT 'BANK_TRANSACTION' FROM DUAL UNION ALL
            SELECT 'LOAN' FROM DUAL UNION ALL
            SELECT 'LOAN_PAYMENT' FROM DUAL
           ) required_tables
     WHERE NOT EXISTS (
            SELECT 1
              FROM USER_TABLES ut
             WHERE ut.TABLE_NAME = required_tables.table_name
           );

    IF v_missing > 0 THEN
        RAISE_APPLICATION_ERROR(-20002,
            'One or more required source tables are missing in HOMEWORKU.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Preflight passed. Current schema: ' || USER);
END;
/

-- ---------------------------------------------------------------------------
-- 1. Controlled cleanup of Warehouse objects only.
--    Facts/bridge/staging are dropped before dimensions.
-- ---------------------------------------------------------------------------
BEGIN
    FOR t IN (
        SELECT TABLE_NAME
          FROM USER_TABLES
         WHERE TABLE_NAME IN (
             'FACT_BANK_TRANSACTION',
             'FACT_LOAN_PAYMENT',
             'BRIDGE_ACCOUNT_CUSTOMER',
             'STG_DW_BANK_TRANSACTION',
             'STG_DW_LOAN_PAYMENT',
             'DW_ETL_EXCLUSION',
             'DW_ETL_EXCEPTION',
             'DIM_EXTERNAL_CUSTOMER',
             'DIM_LOAN',
             'DIM_CUSTOMER',
             'DIM_ACCOUNT',
             'DIM_BRANCH',
             'DIM_TIME'
         )
         ORDER BY CASE TABLE_NAME
             WHEN 'FACT_BANK_TRANSACTION' THEN 1
             WHEN 'FACT_LOAN_PAYMENT' THEN 2
             WHEN 'BRIDGE_ACCOUNT_CUSTOMER' THEN 3
             WHEN 'STG_DW_BANK_TRANSACTION' THEN 4
             WHEN 'STG_DW_LOAN_PAYMENT' THEN 5
             WHEN 'DW_ETL_EXCLUSION' THEN 6
             WHEN 'DW_ETL_EXCEPTION' THEN 7
             WHEN 'DIM_EXTERNAL_CUSTOMER' THEN 8
             WHEN 'DIM_LOAN' THEN 9
             WHEN 'DIM_CUSTOMER' THEN 10
             WHEN 'DIM_ACCOUNT' THEN 11
             WHEN 'DIM_BRANCH' THEN 12
             WHEN 'DIM_TIME' THEN 13
             ELSE 99
         END
    ) LOOP
        EXECUTE IMMEDIATE 'DROP TABLE ' || t.TABLE_NAME ||
                          ' CASCADE CONSTRAINTS PURGE';
        DBMS_OUTPUT.PUT_LINE('Dropped prior Warehouse table: ' || t.TABLE_NAME);
    END LOOP;

    FOR s IN (
        SELECT SEQUENCE_NAME
          FROM USER_SEQUENCES
         WHERE SEQUENCE_NAME IN (
             'DW_BRANCH_SEQ',
             'DW_ACCOUNT_SEQ',
             'DW_CUSTOMER_SEQ',
             'DW_LOAN_SEQ',
             'DW_EXT_CUSTOMER_SEQ'
         )
    ) LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE ' || s.SEQUENCE_NAME;
        DBMS_OUTPUT.PUT_LINE('Dropped prior Warehouse sequence: ' || s.SEQUENCE_NAME);
    END LOOP;
END;
/

-- ---------------------------------------------------------------------------
-- 2. Surrogate-key sequences for physical dimensions.
--    DIM_TIME uses the YYYYMMDD date key and does not need a sequence.
-- ---------------------------------------------------------------------------
CREATE SEQUENCE DW_BRANCH_SEQ       START WITH 1 INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE DW_ACCOUNT_SEQ      START WITH 1 INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE DW_CUSTOMER_SEQ     START WITH 1 INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE DW_LOAN_SEQ         START WITH 1 INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE DW_EXT_CUSTOMER_SEQ START WITH 1 INCREMENT BY 1 NOCACHE;

-- ---------------------------------------------------------------------------
-- 3. ETL control tables: explicit test exclusion register and exception log.
-- ---------------------------------------------------------------------------
CREATE TABLE DW_ETL_EXCLUSION (
    SOURCE_TABLE       VARCHAR2(30)  NOT NULL,
    SOURCE_KEY         VARCHAR2(100) NOT NULL,
    EXCLUSION_REASON   VARCHAR2(500) NOT NULL,
    EVIDENCE_REFERENCE VARCHAR2(200) NOT NULL,
    REGISTERED_AT      TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL,
    REGISTERED_BY      VARCHAR2(30)  NOT NULL,
    CONSTRAINT PK_DW_ETL_EXCLUSION PRIMARY KEY (SOURCE_TABLE, SOURCE_KEY)
);

CREATE TABLE DW_ETL_EXCEPTION (
    SOURCE_TABLE     VARCHAR2(30)  NOT NULL,
    SOURCE_KEY       VARCHAR2(100) NOT NULL,
    EXCEPTION_CODE   VARCHAR2(40)  NOT NULL,
    EXCEPTION_DETAIL VARCHAR2(500) NOT NULL,
    CREATED_AT       TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_DW_ETL_EXCEPTION
        PRIMARY KEY (SOURCE_TABLE, SOURCE_KEY, EXCEPTION_CODE)
);

-- ---------------------------------------------------------------------------
-- 4. Staging tables. These preserve source identifiers and selected source
--    attributes before surrogate-key resolution and fact loading.
-- ---------------------------------------------------------------------------
CREATE TABLE STG_DW_BANK_TRANSACTION (
    SOURCE_TRANSACTION_ID NUMBER(10)    NOT NULL,
    TRANSACTION_DATE      TIMESTAMP     NOT NULL,
    TRANSACTION_TYPE      VARCHAR2(20)  NOT NULL,
    AMOUNT                NUMBER(15,2)  NOT NULL,
    DESCRIPTION           VARCHAR2(200),
    SENDER_ACCOUNT_ID     NUMBER(10)    NOT NULL,
    RECEIVER_ACCOUNT_ID   NUMBER(10),
    ECUSTOMER_ID          NUMBER(10),
    CARD_ID               NUMBER(10),
    EMPLOYEE_ID           NUMBER(10),
    STAGED_AT             TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_STG_DW_BANK_TRX PRIMARY KEY (SOURCE_TRANSACTION_ID)
);

CREATE TABLE STG_DW_LOAN_PAYMENT (
    SOURCE_PAYMENT_ID     NUMBER(10)    NOT NULL,
    LOAN_ID               NUMBER(10)    NOT NULL,
    CUSTOMER_ID           NUMBER(10)    NOT NULL,
    ACCOUNT_ID            NUMBER(10)    NOT NULL,
    PAYMENT_DATE          DATE          NOT NULL,
    PAYMENT_AMOUNT        NUMBER(15,2)  NOT NULL,
    REMAINING_BALANCE     NUMBER(15,2)  NOT NULL,
    PAYMENT_STATUS        VARCHAR2(20)  NOT NULL,
    LATE_FEE              NUMBER(15,2),
    ACCOUNT_CUT_OFF_DATE  DATE,
    STAGED_AT             TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_STG_DW_LOAN_PAY PRIMARY KEY (SOURCE_PAYMENT_ID)
);

INSERT INTO STG_DW_BANK_TRANSACTION (
    SOURCE_TRANSACTION_ID, TRANSACTION_DATE, TRANSACTION_TYPE, AMOUNT,
    DESCRIPTION, SENDER_ACCOUNT_ID, RECEIVER_ACCOUNT_ID, ECUSTOMER_ID,
    CARD_ID, EMPLOYEE_ID
)
SELECT
    TRANSACTION_ID, TRANSACTION_DATE, TRANSACTION_TYPE, AMOUNT,
    DESCRIPTION, SENDER_ACCOUNT_ID, RECEIVER_ACCOUNT_ID, ECUSTOMER_ID,
    CARD_ID, EMPLOYEE_ID
FROM BANK_TRANSACTION;

INSERT INTO STG_DW_LOAN_PAYMENT (
    SOURCE_PAYMENT_ID, LOAN_ID, CUSTOMER_ID, ACCOUNT_ID, PAYMENT_DATE,
    PAYMENT_AMOUNT, REMAINING_BALANCE, PAYMENT_STATUS, LATE_FEE,
    ACCOUNT_CUT_OFF_DATE
)
SELECT
    PAYMENT_ID, LOAN_ID, CUSTOMER_ID, ACCOUNT_ID, PAYMENT_DATE,
    PAYMENT_AMOUNT, REMAINING_BALANCE, PAYMENT_STATUS, LATE_FEE,
    ACCOUNT_CUT_OFF_DATE
FROM LOAN_PAYMENT;

-- ---------------------------------------------------------------------------
-- 5. Register the exact demonstration row inserted by plsql/05_audit.sql.
--    The script's practical example inserts:
--      DEPOSIT / 100 / 'Audit demo deposit' / sender account 1001 /
--      Employee_ID = MIN(Employee_ID), with no receiver, external party or card.
--    We register source keys explicitly; no broad DESCRIPTION LIKE filter is used.
--    If 05_audit.sql was rerun, every matching demonstration row is registered.
-- ---------------------------------------------------------------------------
INSERT INTO DW_ETL_EXCLUSION (
    SOURCE_TABLE, SOURCE_KEY, EXCLUSION_REASON, EVIDENCE_REFERENCE, REGISTERED_BY
)
SELECT
    'BANK_TRANSACTION',
    TO_CHAR(s.SOURCE_TRANSACTION_ID, 'FM9999999990'),
    'Audit demonstration transaction, not a business event; excluded from FACT_BANK_TRANSACTION.',
    'plsql/05_audit.sql section 4: INSERT of Audit demo deposit',
    USER
FROM STG_DW_BANK_TRANSACTION s
WHERE UPPER(TRIM(s.DESCRIPTION)) = 'AUDIT DEMO DEPOSIT'
  AND s.TRANSACTION_TYPE = 'DEPOSIT'
  AND s.AMOUNT = 100
  AND s.SENDER_ACCOUNT_ID = 1001
  AND s.RECEIVER_ACCOUNT_ID IS NULL
  AND s.ECUSTOMER_ID IS NULL
  AND s.CARD_ID IS NULL
  AND s.EMPLOYEE_ID = (SELECT MIN(E.EMPLOYEE_ID) FROM EMPLOYEE E)
  AND NOT EXISTS (
      SELECT 1
        FROM DW_ETL_EXCLUSION x
       WHERE x.SOURCE_TABLE = 'BANK_TRANSACTION'
         AND x.SOURCE_KEY = TO_CHAR(s.SOURCE_TRANSACTION_ID, 'FM9999999990')
  );

-- Log malformed branch addresses and stop if any are found.
INSERT INTO DW_ETL_EXCEPTION (
    SOURCE_TABLE, SOURCE_KEY, EXCEPTION_CODE, EXCEPTION_DETAIL
)
SELECT
    'BRANCH',
    TO_CHAR(b.BRANCH_ID, 'FM9999999990'),
    'INVALID_BRANCH_ADDRESS',
    'Expected exactly three non-empty components: Region, City, Street.'
FROM BRANCH b
WHERE NVL(REGEXP_COUNT(b.ADDRESS, ','), -1) <> 2
   OR TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 1)) IS NULL
   OR TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 2)) IS NULL
   OR TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 3)) IS NULL;

COMMIT;

DECLARE
    v_bad_addresses NUMBER;
    v_bad_payments  NUMBER;
    v_bad_ownership NUMBER;
    v_exclusions    NUMBER;
    v_staged_trx    NUMBER;
    v_staged_pay    NUMBER;
BEGIN
    SELECT COUNT(*)
      INTO v_bad_addresses
      FROM DW_ETL_EXCEPTION
     WHERE SOURCE_TABLE = 'BRANCH'
       AND EXCEPTION_CODE = 'INVALID_BRANCH_ADDRESS';

    IF v_bad_addresses > 0 THEN
        RAISE_APPLICATION_ERROR(-20003,
            'Invalid BRANCH.ADDRESS rows were logged in DW_ETL_EXCEPTION. Fix/approve the address mapping before loading facts.');
    END IF;

    SELECT COUNT(*)
      INTO v_bad_payments
      FROM STG_DW_LOAN_PAYMENT p
      JOIN LOAN l ON l.LOAN_ID = p.LOAN_ID
     WHERE p.CUSTOMER_ID <> l.CUSTOMER_ID
        OR NOT EXISTS (
            SELECT 1
              FROM CUSTOMER_ACCOUNT ca
             WHERE ca.ACCOUNT_ID = p.ACCOUNT_ID
               AND ca.CUSTOMER_ID = p.CUSTOMER_ID
        )
        OR NOT EXISTS (
            SELECT 1
              FROM ACCOUNT a
             WHERE a.ACCOUNT_ID = p.ACCOUNT_ID
        );

    IF v_bad_payments > 0 THEN
        RAISE_APPLICATION_ERROR(-20004,
            'Loan payment customer/account relationships failed validation.');
    END IF;

    SELECT COUNT(*)
      INTO v_bad_ownership
      FROM (
          SELECT ca.ACCOUNT_ID
            FROM CUSTOMER_ACCOUNT ca
           GROUP BY ca.ACCOUNT_ID
          HAVING ABS(SUM(ca.OWNERSHIP_SHARE) - 100) > 0.01
          UNION ALL
          SELECT a.ACCOUNT_ID
            FROM ACCOUNT a
           WHERE NOT EXISTS (
               SELECT 1
                 FROM CUSTOMER_ACCOUNT ca
                WHERE ca.ACCOUNT_ID = a.ACCOUNT_ID
           )
      );

    IF v_bad_ownership > 0 THEN
        RAISE_APPLICATION_ERROR(-20005,
            'Account ownership validation failed: an account is unmapped or shares do not total 100%.');
    END IF;

    SELECT COUNT(*) INTO v_exclusions
      FROM DW_ETL_EXCLUSION
     WHERE SOURCE_TABLE = 'BANK_TRANSACTION';

    SELECT COUNT(*) INTO v_staged_trx FROM STG_DW_BANK_TRANSACTION;
    SELECT COUNT(*) INTO v_staged_pay FROM STG_DW_LOAN_PAYMENT;

    DBMS_OUTPUT.PUT_LINE('Staged transaction rows: ' || v_staged_trx);
    DBMS_OUTPUT.PUT_LINE('Registered audit/demo exclusions: ' || v_exclusions);
    DBMS_OUTPUT.PUT_LINE('Staged loan-payment rows: ' || v_staged_pay);
    DBMS_OUTPUT.PUT_LINE('Pre-load data-quality checks passed.');
END;
/

-- ---------------------------------------------------------------------------
-- 6. Create dimensions and bridge.
-- ---------------------------------------------------------------------------
CREATE TABLE DIM_TIME (
    TIME_KEY       NUMBER(8)    NOT NULL,
    FULL_DATE      DATE         NOT NULL,
    CALENDAR_YEAR  NUMBER(4)    NOT NULL,
    QUARTER_NUMBER NUMBER(1)    NOT NULL,
    QUARTER_LABEL  VARCHAR2(2)  NOT NULL,
    MONTH_NUMBER   NUMBER(2)    NOT NULL,
    MONTH_NAME     VARCHAR2(12) NOT NULL,
    DAY_OF_MONTH   NUMBER(2)    NOT NULL,
    DAY_OF_WEEK    NUMBER(1)    NOT NULL,
    DAY_NAME       VARCHAR2(10) NOT NULL,
    CONSTRAINT PK_DIM_TIME PRIMARY KEY (TIME_KEY),
    CONSTRAINT UQ_DIM_TIME_DATE UNIQUE (FULL_DATE),
    CONSTRAINT CK_DIM_TIME_QTR CHECK (QUARTER_NUMBER BETWEEN 1 AND 4),
    CONSTRAINT CK_DIM_TIME_DOW CHECK (DAY_OF_WEEK BETWEEN 1 AND 7)
);

CREATE TABLE DIM_BRANCH (
    BRANCH_KEY       NUMBER(10)    NOT NULL,
    SOURCE_BRANCH_ID NUMBER(10)    NOT NULL,
    BRANCH_CODE      VARCHAR2(20)  NOT NULL,
    SOURCE_ADDRESS   VARCHAR2(200) NOT NULL,
    REGION           VARCHAR2(100) NOT NULL,
    CITY             VARCHAR2(100) NOT NULL,
    STREET           VARCHAR2(100) NOT NULL,
    CONSTRAINT PK_DIM_BRANCH PRIMARY KEY (BRANCH_KEY),
    CONSTRAINT UQ_DIM_BRANCH_SRC UNIQUE (SOURCE_BRANCH_ID),
    CONSTRAINT UQ_DIM_BRANCH_CODE UNIQUE (BRANCH_CODE)
);

CREATE TABLE DIM_ACCOUNT (
    ACCOUNT_KEY      NUMBER(10)   NOT NULL,
    SOURCE_ACCOUNT_ID NUMBER(10)  NOT NULL,
    ACCOUNT_TYPE     VARCHAR2(20) NOT NULL,
    OPENING_DATE_KEY NUMBER(8)    NOT NULL,
    CONSTRAINT PK_DIM_ACCOUNT PRIMARY KEY (ACCOUNT_KEY),
    CONSTRAINT UQ_DIM_ACCOUNT_SRC UNIQUE (SOURCE_ACCOUNT_ID),
    CONSTRAINT FK_DIM_ACC_OPEN_DATE FOREIGN KEY (OPENING_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY)
);

CREATE TABLE DIM_CUSTOMER (
    CUSTOMER_KEY       NUMBER(10) NOT NULL,
    SOURCE_CUSTOMER_ID NUMBER(10) NOT NULL,
    CONSTRAINT PK_DIM_CUSTOMER PRIMARY KEY (CUSTOMER_KEY),
    CONSTRAINT UQ_DIM_CUSTOMER_SRC UNIQUE (SOURCE_CUSTOMER_ID)
);

CREATE TABLE DIM_LOAN (
    LOAN_KEY            NUMBER(10)   NOT NULL,
    SOURCE_LOAN_ID      NUMBER(10)   NOT NULL,
    LOAN_AMOUNT         NUMBER(15,2) NOT NULL,
    INTEREST_RATE       NUMBER(5,2)  NOT NULL,
    TERM_MONTHS         NUMBER(4)    NOT NULL,
    APPROVAL_STATUS     VARCHAR2(20) NOT NULL,
    APPLICATION_DATE_KEY NUMBER(8)   NOT NULL,
    CONSTRAINT PK_DIM_LOAN PRIMARY KEY (LOAN_KEY),
    CONSTRAINT UQ_DIM_LOAN_SRC UNIQUE (SOURCE_LOAN_ID),
    CONSTRAINT FK_DIM_LOAN_APP_DATE FOREIGN KEY (APPLICATION_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY)
);

CREATE TABLE DIM_EXTERNAL_CUSTOMER (
    EXTERNAL_CUSTOMER_KEY        NUMBER(10)   NOT NULL,
    SOURCE_EXTERNAL_CUSTOMER_ID  NUMBER(10)   NOT NULL,
    BANK_NAME                    VARCHAR2(100) NOT NULL,
    CONSTRAINT PK_DIM_EXT_CUSTOMER PRIMARY KEY (EXTERNAL_CUSTOMER_KEY),
    CONSTRAINT UQ_DIM_EXT_CUSTOMER_SRC UNIQUE (SOURCE_EXTERNAL_CUSTOMER_ID)
);

CREATE TABLE BRIDGE_ACCOUNT_CUSTOMER (
    ACCOUNT_KEY    NUMBER(10) NOT NULL,
    CUSTOMER_KEY   NUMBER(10) NOT NULL,
    OWNERSHIP_SHARE NUMBER(5,2) NOT NULL,
    CONSTRAINT PK_BRIDGE_ACC_CUST PRIMARY KEY (ACCOUNT_KEY, CUSTOMER_KEY),
    CONSTRAINT FK_BRIDGE_ACC FOREIGN KEY (ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_BRIDGE_CUST FOREIGN KEY (CUSTOMER_KEY)
        REFERENCES DIM_CUSTOMER (CUSTOMER_KEY),
    CONSTRAINT CK_BRIDGE_SHARE CHECK (OWNERSHIP_SHARE > 0 AND OWNERSHIP_SHARE <= 100)
);

-- ---------------------------------------------------------------------------
-- 7. Create the two independent fact tables.
--    Source primary keys are retained as fact primary keys / degenerate lineage.
-- ---------------------------------------------------------------------------
CREATE TABLE FACT_BANK_TRANSACTION (
    SOURCE_TRANSACTION_ID NUMBER(10)   NOT NULL,
    TRANSACTION_DATE_KEY  NUMBER(8)    NOT NULL,
    SENDER_ACCOUNT_KEY    NUMBER(10)   NOT NULL,
    RECEIVER_ACCOUNT_KEY  NUMBER(10),
    SENDER_BRANCH_KEY     NUMBER(10)   NOT NULL,
    RECEIVER_BRANCH_KEY   NUMBER(10),
    EXTERNAL_CUSTOMER_KEY  NUMBER(10),
    TRANSACTION_TYPE       VARCHAR2(20) NOT NULL,
    TRANSACTION_AMOUNT     NUMBER(15,2) NOT NULL,
    TRANSACTION_COUNT      NUMBER(1)    DEFAULT 1 NOT NULL,
    CARD_USED_FLAG         CHAR(1)      DEFAULT 'N' NOT NULL,
    CONSTRAINT PK_FACT_BANK_TRX PRIMARY KEY (SOURCE_TRANSACTION_ID),
    CONSTRAINT FK_FBT_TIME FOREIGN KEY (TRANSACTION_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY),
    CONSTRAINT FK_FBT_SENDER_ACC FOREIGN KEY (SENDER_ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_FBT_RECEIVER_ACC FOREIGN KEY (RECEIVER_ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_FBT_SENDER_BR FOREIGN KEY (SENDER_BRANCH_KEY)
        REFERENCES DIM_BRANCH (BRANCH_KEY),
    CONSTRAINT FK_FBT_RECEIVER_BR FOREIGN KEY (RECEIVER_BRANCH_KEY)
        REFERENCES DIM_BRANCH (BRANCH_KEY),
    CONSTRAINT FK_FBT_EXT_CUST FOREIGN KEY (EXTERNAL_CUSTOMER_KEY)
        REFERENCES DIM_EXTERNAL_CUSTOMER (EXTERNAL_CUSTOMER_KEY),
    CONSTRAINT CK_FBT_TYPE CHECK (TRANSACTION_TYPE IN ('DEPOSIT','WITHDRAWAL','TRANSFER')),
    CONSTRAINT CK_FBT_AMOUNT CHECK (TRANSACTION_AMOUNT > 0),
    CONSTRAINT CK_FBT_COUNT CHECK (TRANSACTION_COUNT = 1),
    CONSTRAINT CK_FBT_CARD_FLAG CHECK (CARD_USED_FLAG IN ('Y','N'))
);

CREATE TABLE FACT_LOAN_PAYMENT (
    SOURCE_PAYMENT_ID NUMBER(10)   NOT NULL,
    PAYMENT_DATE_KEY  NUMBER(8)    NOT NULL,
    DUE_DATE_KEY      NUMBER(8),
    LOAN_KEY          NUMBER(10)   NOT NULL,
    CUSTOMER_KEY      NUMBER(10)   NOT NULL,
    ACCOUNT_KEY       NUMBER(10)   NOT NULL,
    BRANCH_KEY        NUMBER(10)   NOT NULL,
    PAYMENT_STATUS    VARCHAR2(20) NOT NULL,
    PAYMENT_AMOUNT    NUMBER(15,2) NOT NULL,
    LATE_FEE          NUMBER(15,2),
    REMAINING_BALANCE NUMBER(15,2) NOT NULL,
    PAYMENT_COUNT     NUMBER(1) DEFAULT 1 NOT NULL,
    DAYS_LATE         NUMBER(5),
    CONSTRAINT PK_FACT_LOAN_PAYMENT PRIMARY KEY (SOURCE_PAYMENT_ID),
    CONSTRAINT FK_FLP_PAY_DATE FOREIGN KEY (PAYMENT_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY),
    CONSTRAINT FK_FLP_DUE_DATE FOREIGN KEY (DUE_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY),
    CONSTRAINT FK_FLP_LOAN FOREIGN KEY (LOAN_KEY)
        REFERENCES DIM_LOAN (LOAN_KEY),
    CONSTRAINT FK_FLP_CUSTOMER FOREIGN KEY (CUSTOMER_KEY)
        REFERENCES DIM_CUSTOMER (CUSTOMER_KEY),
    CONSTRAINT FK_FLP_ACCOUNT FOREIGN KEY (ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_FLP_BRANCH FOREIGN KEY (BRANCH_KEY)
        REFERENCES DIM_BRANCH (BRANCH_KEY),
    CONSTRAINT CK_FLP_STATUS CHECK (PAYMENT_STATUS IN ('PAID','LATE','PENDING')),
    CONSTRAINT CK_FLP_AMOUNT CHECK (PAYMENT_AMOUNT > 0),
    CONSTRAINT CK_FLP_REMAINING CHECK (REMAINING_BALANCE >= 0),
    CONSTRAINT CK_FLP_COUNT CHECK (PAYMENT_COUNT = 1),
    CONSTRAINT CK_FLP_DAYS_LATE CHECK (DAYS_LATE IS NULL OR DAYS_LATE >= 0)
);

-- ---------------------------------------------------------------------------
-- 8. Populate the conformed date dimension.
--    Include transaction/payment/due/application/account-opening dates.
--    The range is extended to complete calendar years at both ends.
-- ---------------------------------------------------------------------------
DECLARE
    v_min_date DATE;
    v_max_date DATE;
    v_start    DATE;
    v_end      DATE;
BEGIN
    SELECT MIN(SOURCE_DATE), MAX(SOURCE_DATE)
      INTO v_min_date, v_max_date
      FROM (
          SELECT CAST(t.TRANSACTION_DATE AS DATE) AS SOURCE_DATE
            FROM STG_DW_BANK_TRANSACTION t
           WHERE NOT EXISTS (
               SELECT 1
                 FROM DW_ETL_EXCLUSION x
                WHERE x.SOURCE_TABLE = 'BANK_TRANSACTION'
                  AND x.SOURCE_KEY = TO_CHAR(t.SOURCE_TRANSACTION_ID, 'FM9999999990')
           )
          UNION ALL
          SELECT p.PAYMENT_DATE FROM STG_DW_LOAN_PAYMENT p
          UNION ALL
          SELECT p.ACCOUNT_CUT_OFF_DATE
            FROM STG_DW_LOAN_PAYMENT p
           WHERE p.ACCOUNT_CUT_OFF_DATE IS NOT NULL
          UNION ALL
          SELECT l.APPLICATION_DATE FROM LOAN l
          UNION ALL
          SELECT a.OPENING_DATE FROM ACCOUNT a
      );

    IF v_min_date IS NULL OR v_max_date IS NULL THEN
        RAISE_APPLICATION_ERROR(-20006,
            'Cannot determine the date range for DIM_TIME. Check source dates.');
    END IF;

    v_start := TRUNC(v_min_date, 'YYYY');
    v_end   := ADD_MONTHS(TRUNC(v_max_date, 'YYYY'), 12) - 1;

    INSERT INTO DIM_TIME (
        TIME_KEY, FULL_DATE, CALENDAR_YEAR, QUARTER_NUMBER, QUARTER_LABEL,
        MONTH_NUMBER, MONTH_NAME, DAY_OF_MONTH, DAY_OF_WEEK, DAY_NAME
    )
    SELECT
        TO_NUMBER(TO_CHAR(d.DAY_DATE, 'YYYYMMDD')),
        d.DAY_DATE,
        TO_NUMBER(TO_CHAR(d.DAY_DATE, 'YYYY')),
        TO_NUMBER(TO_CHAR(d.DAY_DATE, 'Q')),
        'Q' || TO_CHAR(d.DAY_DATE, 'Q'),
        TO_NUMBER(TO_CHAR(d.DAY_DATE, 'MM')),
        TRIM(TO_CHAR(d.DAY_DATE, 'FMMonth', 'NLS_DATE_LANGUAGE=ENGLISH')),
        TO_NUMBER(TO_CHAR(d.DAY_DATE, 'DD')),
        TO_NUMBER(d.DAY_DATE - TRUNC(d.DAY_DATE, 'IW')) + 1,
        TRIM(TO_CHAR(d.DAY_DATE, 'FMDAY', 'NLS_DATE_LANGUAGE=ENGLISH'))
    FROM (
        SELECT v_start + LEVEL - 1 AS DAY_DATE
          FROM DUAL
        CONNECT BY LEVEL <= (v_end - v_start) + 1
    ) d;

    DBMS_OUTPUT.PUT_LINE('DIM_TIME loaded from ' ||
        TO_CHAR(v_start, 'YYYY-MM-DD') || ' through ' ||
        TO_CHAR(v_end, 'YYYY-MM-DD'));
END;
/

-- ---------------------------------------------------------------------------
-- 9. Populate dimensions and the M:N bridge.
-- ---------------------------------------------------------------------------
INSERT INTO DIM_BRANCH (
    BRANCH_KEY, SOURCE_BRANCH_ID, BRANCH_CODE, SOURCE_ADDRESS,
    REGION, CITY, STREET
)
SELECT
    DW_BRANCH_SEQ.NEXTVAL,
    b.BRANCH_ID,
    b.BRANCH_CODE,
    b.ADDRESS,
    TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 1)),
    TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 2)),
    TRIM(REGEXP_SUBSTR(b.ADDRESS, '[^,]+', 1, 3))
FROM BRANCH b;

INSERT INTO DIM_ACCOUNT (
    ACCOUNT_KEY, SOURCE_ACCOUNT_ID, ACCOUNT_TYPE, OPENING_DATE_KEY
)
SELECT
    DW_ACCOUNT_SEQ.NEXTVAL,
    a.ACCOUNT_ID,
    a.ACCOUNT_TYPE,
    TO_NUMBER(TO_CHAR(TRUNC(a.OPENING_DATE), 'YYYYMMDD'))
FROM ACCOUNT a;

INSERT INTO DIM_CUSTOMER (
    CUSTOMER_KEY, SOURCE_CUSTOMER_ID
)
SELECT
    DW_CUSTOMER_SEQ.NEXTVAL,
    c.CUSTOMER_ID
FROM CUSTOMER c;

INSERT INTO DIM_LOAN (
    LOAN_KEY, SOURCE_LOAN_ID, LOAN_AMOUNT, INTEREST_RATE,
    TERM_MONTHS, APPROVAL_STATUS, APPLICATION_DATE_KEY
)
SELECT
    DW_LOAN_SEQ.NEXTVAL,
    l.LOAN_ID,
    l.LOAN_AMOUNT,
    l.INTEREST_RATE,
    l.TERM,
    l.APPROVAL_STATUS,
    TO_NUMBER(TO_CHAR(TRUNC(l.APPLICATION_DATE), 'YYYYMMDD'))
FROM LOAN l;

INSERT INTO DIM_EXTERNAL_CUSTOMER (
    EXTERNAL_CUSTOMER_KEY, SOURCE_EXTERNAL_CUSTOMER_ID, BANK_NAME
)
SELECT
    DW_EXT_CUSTOMER_SEQ.NEXTVAL,
    e.ECUSTOMER_ID,
    e.BANK_NAME
FROM EXTERNAL_CUSTOMER e;

INSERT INTO BRIDGE_ACCOUNT_CUSTOMER (
    ACCOUNT_KEY, CUSTOMER_KEY, OWNERSHIP_SHARE
)
SELECT
    da.ACCOUNT_KEY,
    dc.CUSTOMER_KEY,
    ca.OWNERSHIP_SHARE
FROM CUSTOMER_ACCOUNT ca
JOIN DIM_ACCOUNT da
  ON da.SOURCE_ACCOUNT_ID = ca.ACCOUNT_ID
JOIN DIM_CUSTOMER dc
  ON dc.SOURCE_CUSTOMER_ID = ca.CUSTOMER_ID;

-- ---------------------------------------------------------------------------
-- 10. Load FACT_BANK_TRANSACTION.
--     The default branch is always the sender account's branch.
--     Receiver branch is a separate analytical role, not part of sender totals.
-- ---------------------------------------------------------------------------
INSERT INTO FACT_BANK_TRANSACTION (
    SOURCE_TRANSACTION_ID,
    TRANSACTION_DATE_KEY,
    SENDER_ACCOUNT_KEY,
    RECEIVER_ACCOUNT_KEY,
    SENDER_BRANCH_KEY,
    RECEIVER_BRANCH_KEY,
    EXTERNAL_CUSTOMER_KEY,
    TRANSACTION_TYPE,
    TRANSACTION_AMOUNT,
    TRANSACTION_COUNT,
    CARD_USED_FLAG
)
SELECT
    s.SOURCE_TRANSACTION_ID,
    dt.TIME_KEY,
    da_sender.ACCOUNT_KEY,
    da_receiver.ACCOUNT_KEY,
    db_sender.BRANCH_KEY,
    db_receiver.BRANCH_KEY,
    de.EXTERNAL_CUSTOMER_KEY,
    s.TRANSACTION_TYPE,
    s.AMOUNT,
    1,
    CASE WHEN s.CARD_ID IS NOT NULL THEN 'Y' ELSE 'N' END
FROM STG_DW_BANK_TRANSACTION s
JOIN DIM_TIME dt
  ON dt.FULL_DATE = TRUNC(CAST(s.TRANSACTION_DATE AS DATE))
JOIN DIM_ACCOUNT da_sender
  ON da_sender.SOURCE_ACCOUNT_ID = s.SENDER_ACCOUNT_ID
JOIN ACCOUNT a_sender
  ON a_sender.ACCOUNT_ID = s.SENDER_ACCOUNT_ID
JOIN DIM_BRANCH db_sender
  ON db_sender.SOURCE_BRANCH_ID = a_sender.BRANCH_ID
LEFT JOIN DIM_ACCOUNT da_receiver
  ON da_receiver.SOURCE_ACCOUNT_ID = s.RECEIVER_ACCOUNT_ID
LEFT JOIN ACCOUNT a_receiver
  ON a_receiver.ACCOUNT_ID = s.RECEIVER_ACCOUNT_ID
LEFT JOIN DIM_BRANCH db_receiver
  ON db_receiver.SOURCE_BRANCH_ID = a_receiver.BRANCH_ID
LEFT JOIN DIM_EXTERNAL_CUSTOMER de
  ON de.SOURCE_EXTERNAL_CUSTOMER_ID = s.ECUSTOMER_ID
WHERE NOT EXISTS (
    SELECT 1
      FROM DW_ETL_EXCLUSION x
     WHERE x.SOURCE_TABLE = 'BANK_TRANSACTION'
       AND x.SOURCE_KEY = TO_CHAR(s.SOURCE_TRANSACTION_ID, 'FM9999999990')
);

-- ---------------------------------------------------------------------------
-- 11. Load FACT_LOAN_PAYMENT.
--     Branch is derived from the account used for the payment.
--     ACCOUNT_CUT_OFF_DATE is mapped to DUE_DATE_KEY (validated seed logic).
-- ---------------------------------------------------------------------------
INSERT INTO FACT_LOAN_PAYMENT (
    SOURCE_PAYMENT_ID,
    PAYMENT_DATE_KEY,
    DUE_DATE_KEY,
    LOAN_KEY,
    CUSTOMER_KEY,
    ACCOUNT_KEY,
    BRANCH_KEY,
    PAYMENT_STATUS,
    PAYMENT_AMOUNT,
    LATE_FEE,
    REMAINING_BALANCE,
    PAYMENT_COUNT,
    DAYS_LATE
)
SELECT
    p.SOURCE_PAYMENT_ID,
    dt_payment.TIME_KEY,
    dt_due.TIME_KEY,
    dl.LOAN_KEY,
    dc.CUSTOMER_KEY,
    da.ACCOUNT_KEY,
    db.BRANCH_KEY,
    p.PAYMENT_STATUS,
    p.PAYMENT_AMOUNT,
    p.LATE_FEE,
    p.REMAINING_BALANCE,
    1,
    CASE
        WHEN p.ACCOUNT_CUT_OFF_DATE IS NULL THEN NULL
        ELSE GREATEST(TRUNC(p.PAYMENT_DATE) - TRUNC(p.ACCOUNT_CUT_OFF_DATE), 0)
    END
FROM STG_DW_LOAN_PAYMENT p
JOIN DIM_TIME dt_payment
  ON dt_payment.FULL_DATE = TRUNC(p.PAYMENT_DATE)
LEFT JOIN DIM_TIME dt_due
  ON dt_due.FULL_DATE = TRUNC(p.ACCOUNT_CUT_OFF_DATE)
JOIN DIM_LOAN dl
  ON dl.SOURCE_LOAN_ID = p.LOAN_ID
JOIN DIM_CUSTOMER dc
  ON dc.SOURCE_CUSTOMER_ID = p.CUSTOMER_ID
JOIN DIM_ACCOUNT da
  ON da.SOURCE_ACCOUNT_ID = p.ACCOUNT_ID
JOIN ACCOUNT a
  ON a.ACCOUNT_ID = p.ACCOUNT_ID
JOIN DIM_BRANCH db
  ON db.SOURCE_BRANCH_ID = a.BRANCH_ID;

COMMIT;

-- ---------------------------------------------------------------------------
-- 12. Useful indexes for the initial OLAP access paths.
--     Quarterly partitioning is implemented separately in 03_partitioning.sql.
-- ---------------------------------------------------------------------------
CREATE INDEX IX_FBT_DATE_BRANCH
    ON FACT_BANK_TRANSACTION (TRANSACTION_DATE_KEY, SENDER_BRANCH_KEY);

CREATE INDEX IX_FBT_SENDER_ACCOUNT
    ON FACT_BANK_TRANSACTION (SENDER_ACCOUNT_KEY);

CREATE INDEX IX_FLP_DATE_BRANCH
    ON FACT_LOAN_PAYMENT (PAYMENT_DATE_KEY, BRANCH_KEY);

CREATE INDEX IX_FLP_LOAN
    ON FACT_LOAN_PAYMENT (LOAN_KEY);

CREATE INDEX IX_BRIDGE_CUST
    ON BRIDGE_ACCOUNT_CUSTOMER (CUSTOMER_KEY);

-- ---------------------------------------------------------------------------
-- 13. Reconciliation: row counts and additive amounts must match eligible source.
--     Transaction source excludes only rows registered by source key/reason.
--     Loan payments have no current approved test exclusions.
-- ---------------------------------------------------------------------------
PROMPT ---------------- Warehouse dimension and bridge counts ----------------
SELECT 'DIM_TIME' AS OBJECT_NAME, COUNT(*) AS ROWS_COUNT FROM DIM_TIME
UNION ALL SELECT 'DIM_BRANCH', COUNT(*) FROM DIM_BRANCH
UNION ALL SELECT 'DIM_ACCOUNT', COUNT(*) FROM DIM_ACCOUNT
UNION ALL SELECT 'DIM_CUSTOMER', COUNT(*) FROM DIM_CUSTOMER
UNION ALL SELECT 'DIM_LOAN', COUNT(*) FROM DIM_LOAN
UNION ALL SELECT 'DIM_EXTERNAL_CUSTOMER', COUNT(*) FROM DIM_EXTERNAL_CUSTOMER
UNION ALL SELECT 'BRIDGE_ACCOUNT_CUSTOMER', COUNT(*) FROM BRIDGE_ACCOUNT_CUSTOMER
ORDER BY 1;

PROMPT ---------------- Fact reconciliation ----------------
SELECT *
FROM (
    SELECT
        'SOURCE_BANK_TRANSACTION_ELIGIBLE' AS OBJECT_NAME,
        COUNT(*) AS ROWS_COUNT,
        NVL(SUM(t.AMOUNT), 0) AS AMOUNT_TOTAL
    FROM BANK_TRANSACTION t
    WHERE NOT EXISTS (
        SELECT 1
          FROM DW_ETL_EXCLUSION x
         WHERE x.SOURCE_TABLE = 'BANK_TRANSACTION'
           AND x.SOURCE_KEY = TO_CHAR(t.TRANSACTION_ID, 'FM9999999990')
    )
    UNION ALL
    SELECT
        'FACT_BANK_TRANSACTION',
        COUNT(*),
        NVL(SUM(f.TRANSACTION_AMOUNT), 0)
    FROM FACT_BANK_TRANSACTION f
    UNION ALL
    SELECT
        'SOURCE_LOAN_PAYMENT',
        COUNT(*),
        NVL(SUM(p.PAYMENT_AMOUNT), 0)
    FROM LOAN_PAYMENT p
    UNION ALL
    SELECT
        'FACT_LOAN_PAYMENT',
        COUNT(*),
        NVL(SUM(f.PAYMENT_AMOUNT), 0)
    FROM FACT_LOAN_PAYMENT f
)
ORDER BY OBJECT_NAME;

PROMPT ---------------- Late fee and ETL control checks ----------------
SELECT
    COUNT(*) AS FACT_PAYMENT_ROWS,
    NVL(SUM(LATE_FEE), 0) AS FACT_LATE_FEES,
    SUM(CASE WHEN PAYMENT_STATUS = 'LATE' THEN 1 ELSE 0 END) AS LATE_ROWS,
    SUM(CASE WHEN PAYMENT_STATUS = 'PAID' THEN 1 ELSE 0 END) AS PAID_ROWS
FROM FACT_LOAN_PAYMENT;

SELECT SOURCE_TABLE, COUNT(*) AS EXCLUDED_SOURCE_ROWS
FROM DW_ETL_EXCLUSION
GROUP BY SOURCE_TABLE
ORDER BY SOURCE_TABLE;

SELECT SOURCE_TABLE, SOURCE_KEY, EXCEPTION_CODE, EXCEPTION_DETAIL
FROM DW_ETL_EXCEPTION
ORDER BY SOURCE_TABLE, SOURCE_KEY;

PROMPT ============================================================
PROMPT 02_fact_dimensions.sql completed.
PROMPT Review reconciliation counts and totals before running file 03.
PROMPT ============================================================
