-- ============================================================================
-- Advanced Database Project - Data Warehouse
-- File: data-warehouse/03_partitioning.sql
-- Owner: Khadija (Warehouse / OLAP)
-- Implementation support: Heba (review and execution support)
-- Execution user: HOMEWORKU
-- Target: Oracle Database 11g Enterprise Edition
--
-- PURPOSE
--   Convert FACT_BANK_TRANSACTION to quarterly RANGE partitioning on
--   TRANSACTION_DATE_KEY (numeric YYYYMMDD).
--
-- IMPORTANT PRECONDITIONS
--   1. Run 02_fact_dimensions.sql successfully first.
--   2. Run this file as HOMEWORKU, before creating Materialized Views.
--   3. V$OPTION must report Partitioning = TRUE.
--   4. The applicable Oracle Partitioning option license/authorization must
--      be confirmed by the institution / database administrator. A TRUE
--      V$OPTION value confirms technical availability, not license rights.
--   5. Take a VM/database backup or snapshot before this one-time cutover.
--
-- METHOD
--   Oracle 11g does not use the later in-place MODIFY PARTITION BY workflow.
--   This file builds a partitioned replacement table, copies and reconciles
--   all rows, renames the original as a temporary backup, swaps table names,
--   validates again, then removes the old non-partitioned table.
--
-- RE-RUN SAFETY
--   This is a ONE-TIME structural conversion. It refuses to run if the target
--   is already partitioned or if a prior *_PRT / *_OLD table exists. Do not
--   delete such recovery tables without inspection.
--
-- INDEX DESIGN
--   The PK is SOURCE_TRANSACTION_ID, which does not contain the partition key.
--   Therefore its unique index is a nonpartitioned global index. The two
--   nonunique analytical indexes are LOCAL indexes.
-- ============================================================================

SET DEFINE OFF;
SET SERVEROUTPUT ON;
WHENEVER SQLERROR EXIT SQL.SQLCODE

PROMPT ============================================================
PROMPT 03_partitioning.sql - quarterly RANGE partitioning
PROMPT Expected connection: HOMEWORKU
PROMPT ============================================================

-- ---------------------------------------------------------------------------
-- 0. Preflight. This block performs checks only; it does not change objects.
-- ---------------------------------------------------------------------------
DECLARE
    v_user              VARCHAR2(30) := USER;
    v_partition_option  VARCHAR2(10);
    v_partitioned       VARCHAR2(3);
    v_count             NUMBER;
BEGIN
    IF v_user <> 'HOMEWORKU' THEN
        RAISE_APPLICATION_ERROR(-20100,
            'Wrong schema. Connect as HOMEWORKU before running this file.');
    END IF;

    SELECT VALUE
      INTO v_partition_option
      FROM V$OPTION
     WHERE PARAMETER = 'Partitioning';

    IF NVL(UPPER(v_partition_option), 'FALSE') <> 'TRUE' THEN
        RAISE_APPLICATION_ERROR(-20101,
            'Oracle Partitioning option is not enabled in this instance.');
    END IF;

    SELECT COUNT(*)
      INTO v_count
      FROM USER_TABLES
     WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION';

    IF v_count <> 1 THEN
        RAISE_APPLICATION_ERROR(-20102,
            'FACT_BANK_TRANSACTION is missing. Run 02_fact_dimensions.sql first.');
    END IF;

    SELECT PARTITIONED
      INTO v_partitioned
      FROM USER_TABLES
     WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION';

    IF v_partitioned = 'YES' THEN
        RAISE_APPLICATION_ERROR(-20103,
            'FACT_BANK_TRANSACTION is already partitioned. Do not rerun this conversion.');
    END IF;

    SELECT COUNT(*)
      INTO v_count
      FROM USER_TABLES
     WHERE TABLE_NAME IN (
         'FACT_BANK_TRANSACTION_PRT',
         'FACT_BANK_TRANSACTION_OLD'
     );

    IF v_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20104,
            'A prior _PRT or _OLD table exists. Inspect recovery state before proceeding.');
    END IF;

    -- The replacement process drops the original table after validation.
    -- Refuse to proceed if another table has a foreign key referencing its PK/UK.
    SELECT COUNT(*)
      INTO v_count
      FROM USER_CONSTRAINTS child_c
     WHERE child_c.CONSTRAINT_TYPE = 'R'
       AND child_c.R_CONSTRAINT_NAME IN (
           SELECT parent_c.CONSTRAINT_NAME
             FROM USER_CONSTRAINTS parent_c
            WHERE parent_c.TABLE_NAME = 'FACT_BANK_TRANSACTION'
              AND parent_c.CONSTRAINT_TYPE IN ('P', 'U')
       );

    IF v_count > 0 THEN
        RAISE_APPLICATION_ERROR(-20105,
            'Other tables reference FACT_BANK_TRANSACTION. Review dependencies before conversion.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Preflight passed. Schema: ' || v_user);
    DBMS_OUTPUT.PUT_LINE('Partitioning option: ' || v_partition_option);
    DBMS_OUTPUT.PUT_LINE('Current FACT_BANK_TRANSACTION is not partitioned.');
    DBMS_OUTPUT.PUT_LINE('No prior replacement/recovery table or inbound FK was found.');
END;
/

-- ---------------------------------------------------------------------------
-- 1. Create an equivalent partitioned replacement.
--    Bounds are exclusive upper bounds on numeric YYYYMMDD keys.
-- ---------------------------------------------------------------------------
CREATE TABLE FACT_BANK_TRANSACTION_PRT (
    SOURCE_TRANSACTION_ID NUMBER(10)    NOT NULL,
    TRANSACTION_DATE_KEY  NUMBER(8)     NOT NULL,
    SENDER_ACCOUNT_KEY    NUMBER(10)    NOT NULL,
    RECEIVER_ACCOUNT_KEY  NUMBER(10),
    SENDER_BRANCH_KEY     NUMBER(10)    NOT NULL,
    RECEIVER_BRANCH_KEY   NUMBER(10),
    EXTERNAL_CUSTOMER_KEY  NUMBER(10),
    TRANSACTION_TYPE       VARCHAR2(20) NOT NULL,
    TRANSACTION_AMOUNT     NUMBER(15,2) NOT NULL,
    TRANSACTION_COUNT      NUMBER(1) DEFAULT 1 NOT NULL,
    CARD_USED_FLAG         CHAR(1) DEFAULT 'N' NOT NULL,

    CONSTRAINT FK_FBT_PRT_TIME FOREIGN KEY (TRANSACTION_DATE_KEY)
        REFERENCES DIM_TIME (TIME_KEY),
    CONSTRAINT FK_FBT_PRT_SENDER_ACC FOREIGN KEY (SENDER_ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_FBT_PRT_RECEIVER_ACC FOREIGN KEY (RECEIVER_ACCOUNT_KEY)
        REFERENCES DIM_ACCOUNT (ACCOUNT_KEY),
    CONSTRAINT FK_FBT_PRT_SENDER_BR FOREIGN KEY (SENDER_BRANCH_KEY)
        REFERENCES DIM_BRANCH (BRANCH_KEY),
    CONSTRAINT FK_FBT_PRT_RECEIVER_BR FOREIGN KEY (RECEIVER_BRANCH_KEY)
        REFERENCES DIM_BRANCH (BRANCH_KEY),
    CONSTRAINT FK_FBT_PRT_EXT_CUST FOREIGN KEY (EXTERNAL_CUSTOMER_KEY)
        REFERENCES DIM_EXTERNAL_CUSTOMER (EXTERNAL_CUSTOMER_KEY),
    CONSTRAINT CK_FBT_PRT_TYPE CHECK
        (TRANSACTION_TYPE IN ('DEPOSIT','WITHDRAWAL','TRANSFER')),
    CONSTRAINT CK_FBT_PRT_AMOUNT CHECK (TRANSACTION_AMOUNT > 0),
    CONSTRAINT CK_FBT_PRT_COUNT CHECK (TRANSACTION_COUNT = 1),
    CONSTRAINT CK_FBT_PRT_CARD_FLAG CHECK (CARD_USED_FLAG IN ('Y','N'))
)
PARTITION BY RANGE (TRANSACTION_DATE_KEY)
(
    PARTITION P_BEFORE_2025Q4 VALUES LESS THAN (20251001),
    PARTITION P_2025_Q4       VALUES LESS THAN (20260101),
    PARTITION P_2026_Q1       VALUES LESS THAN (20260401),
    PARTITION P_2026_Q2       VALUES LESS THAN (20260701),
    PARTITION P_2026_Q3       VALUES LESS THAN (20261001),
    PARTITION P_2026_Q4       VALUES LESS THAN (20270101),
    PARTITION P_2027_Q1       VALUES LESS THAN (20270401),
    PARTITION P_2027_Q2       VALUES LESS THAN (20270701),
    PARTITION P_2027_Q3       VALUES LESS THAN (20271001),
    PARTITION P_2027_Q4       VALUES LESS THAN (20280101),
    PARTITION P_FUTURE        VALUES LESS THAN (MAXVALUE)
);

PROMPT Partitioned replacement table created.

-- ---------------------------------------------------------------------------
-- 2. Create the global unique index needed by the source-key primary key.
--    It is nonpartitioned (global) because SOURCE_TRANSACTION_ID does not
--    contain TRANSACTION_DATE_KEY.
-- ---------------------------------------------------------------------------
CREATE UNIQUE INDEX UX_FBT_PRT_SOURCE_ID
    ON FACT_BANK_TRANSACTION_PRT (SOURCE_TRANSACTION_ID);

ALTER TABLE FACT_BANK_TRANSACTION_PRT
    ADD CONSTRAINT PK_FACT_BANK_TRX_PRT
    PRIMARY KEY (SOURCE_TRANSACTION_ID)
    USING INDEX UX_FBT_PRT_SOURCE_ID;

-- Local nonunique indexes for time/branch and sender-account access paths.
CREATE INDEX IX_FBT_PRT_DATE_BRANCH
    ON FACT_BANK_TRANSACTION_PRT (TRANSACTION_DATE_KEY, SENDER_BRANCH_KEY)
    LOCAL;

CREATE INDEX IX_FBT_PRT_SENDER_ACCOUNT
    ON FACT_BANK_TRANSACTION_PRT (SENDER_ACCOUNT_KEY)
    LOCAL;

-- ---------------------------------------------------------------------------
-- 3. Copy all current fact rows into the partitioned replacement.
-- ---------------------------------------------------------------------------
INSERT INTO FACT_BANK_TRANSACTION_PRT (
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
FROM FACT_BANK_TRANSACTION;

COMMIT;
PROMPT Rows copied to partitioned replacement.

-- ---------------------------------------------------------------------------
-- 4. Pre-cutover reconciliation. Stop if any row or amount differs.
-- ---------------------------------------------------------------------------
DECLARE
    v_old_count NUMBER;
    v_new_count NUMBER;
    v_old_sum   NUMBER;
    v_new_sum   NUMBER;
    v_old_min   NUMBER;
    v_new_min   NUMBER;
    v_old_max   NUMBER;
    v_new_max   NUMBER;
    v_old_only  NUMBER;
    v_new_only  NUMBER;
BEGIN
    SELECT COUNT(*), NVL(SUM(TRANSACTION_AMOUNT), 0),
           MIN(TRANSACTION_DATE_KEY), MAX(TRANSACTION_DATE_KEY)
      INTO v_old_count, v_old_sum, v_old_min, v_old_max
      FROM FACT_BANK_TRANSACTION;

    SELECT COUNT(*), NVL(SUM(TRANSACTION_AMOUNT), 0),
           MIN(TRANSACTION_DATE_KEY), MAX(TRANSACTION_DATE_KEY)
      INTO v_new_count, v_new_sum, v_new_min, v_new_max
      FROM FACT_BANK_TRANSACTION_PRT;

    SELECT COUNT(*)
      INTO v_old_only
      FROM (
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION
          MINUS
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION_PRT
      );

    SELECT COUNT(*)
      INTO v_new_only
      FROM (
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION_PRT
          MINUS
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION
      );

    DBMS_OUTPUT.PUT_LINE('Original rows: ' || v_old_count ||
                         '; replacement rows: ' || v_new_count);
    DBMS_OUTPUT.PUT_LINE('Original amount: ' || TO_CHAR(v_old_sum, 'FM999999999999990D00') ||
                         '; replacement amount: ' || TO_CHAR(v_new_sum, 'FM999999999999990D00'));
    DBMS_OUTPUT.PUT_LINE('Rows only in original: ' || v_old_only ||
                         '; rows only in replacement: ' || v_new_only);

    IF v_old_count <> v_new_count
       OR v_old_sum <> v_new_sum
       OR NVL(v_old_min, -1) <> NVL(v_new_min, -1)
       OR NVL(v_old_max, -1) <> NVL(v_new_max, -1)
       OR v_old_only <> 0
       OR v_new_only <> 0 THEN
        RAISE_APPLICATION_ERROR(-20110,
            'Pre-cutover reconciliation failed. Original table has been preserved.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Pre-cutover reconciliation PASSED.');
END;
/

-- ---------------------------------------------------------------------------
-- 5. Cutover. Keep the old table temporarily for a second validation.
-- ---------------------------------------------------------------------------
ALTER TABLE FACT_BANK_TRANSACTION
    RENAME TO FACT_BANK_TRANSACTION_OLD;

ALTER TABLE FACT_BANK_TRANSACTION_PRT
    RENAME TO FACT_BANK_TRANSACTION;

-- ---------------------------------------------------------------------------
-- 6. Post-cutover validation against the preserved old table.
-- ---------------------------------------------------------------------------
DECLARE
    v_old_count NUMBER;
    v_new_count NUMBER;
    v_old_sum   NUMBER;
    v_new_sum   NUMBER;
    v_old_only  NUMBER;
    v_new_only  NUMBER;
    v_partitioned VARCHAR2(3);
BEGIN
    SELECT COUNT(*), NVL(SUM(TRANSACTION_AMOUNT), 0)
      INTO v_old_count, v_old_sum
      FROM FACT_BANK_TRANSACTION_OLD;

    SELECT COUNT(*), NVL(SUM(TRANSACTION_AMOUNT), 0)
      INTO v_new_count, v_new_sum
      FROM FACT_BANK_TRANSACTION;

    SELECT PARTITIONED
      INTO v_partitioned
      FROM USER_TABLES
     WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION';

    SELECT COUNT(*)
      INTO v_old_only
      FROM (
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION_OLD
          MINUS
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION
      );

    SELECT COUNT(*)
      INTO v_new_only
      FROM (
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION
          MINUS
          SELECT SOURCE_TRANSACTION_ID, TRANSACTION_DATE_KEY,
                 SENDER_ACCOUNT_KEY, RECEIVER_ACCOUNT_KEY,
                 SENDER_BRANCH_KEY, RECEIVER_BRANCH_KEY,
                 EXTERNAL_CUSTOMER_KEY, TRANSACTION_TYPE,
                 TRANSACTION_AMOUNT, TRANSACTION_COUNT, CARD_USED_FLAG
            FROM FACT_BANK_TRANSACTION_OLD
      );

    IF v_partitioned <> 'YES'
       OR v_old_count <> v_new_count
       OR v_old_sum <> v_new_sum
       OR v_old_only <> 0
       OR v_new_only <> 0 THEN
        RAISE_APPLICATION_ERROR(-20111,
            'Post-cutover validation failed. FACT_BANK_TRANSACTION_OLD is retained for recovery.');
    END IF;

    DBMS_OUTPUT.PUT_LINE('Post-cutover validation PASSED.');
    DBMS_OUTPUT.PUT_LINE('Partitioned table rows: ' || v_new_count);
    DBMS_OUTPUT.PUT_LINE('Partitioned table amount: ' ||
                         TO_CHAR(v_new_sum, 'FM999999999999990D00'));
END;
/

-- ---------------------------------------------------------------------------
-- 7. Remove old nonpartitioned table only after both validations pass.
-- ---------------------------------------------------------------------------
DROP TABLE FACT_BANK_TRANSACTION_OLD PURGE;

-- Restore the established constraint/index names used by the design docs.
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT PK_FACT_BANK_TRX_PRT
    TO PK_FACT_BANK_TRX;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_TIME
    TO FK_FBT_TIME;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_SENDER_ACC
    TO FK_FBT_SENDER_ACC;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_RECEIVER_ACC
    TO FK_FBT_RECEIVER_ACC;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_SENDER_BR
    TO FK_FBT_SENDER_BR;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_RECEIVER_BR
    TO FK_FBT_RECEIVER_BR;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT FK_FBT_PRT_EXT_CUST
    TO FK_FBT_EXT_CUST;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT CK_FBT_PRT_TYPE
    TO CK_FBT_TYPE;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT CK_FBT_PRT_AMOUNT
    TO CK_FBT_AMOUNT;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT CK_FBT_PRT_COUNT
    TO CK_FBT_COUNT;
ALTER TABLE FACT_BANK_TRANSACTION RENAME CONSTRAINT CK_FBT_PRT_CARD_FLAG
    TO CK_FBT_CARD_FLAG;

ALTER INDEX UX_FBT_PRT_SOURCE_ID RENAME TO PK_FACT_BANK_TRX;
ALTER INDEX IX_FBT_PRT_DATE_BRANCH RENAME TO IX_FBT_DATE_BRANCH;
ALTER INDEX IX_FBT_PRT_SENDER_ACCOUNT RENAME TO IX_FBT_SENDER_ACCOUNT;

COMMIT;

-- ---------------------------------------------------------------------------
-- 8. Final metadata and row-count checks.
-- ---------------------------------------------------------------------------
PROMPT ---------------- FACT_BANK_TRANSACTION partition status ----------------
SELECT TABLE_NAME, PARTITIONED
FROM USER_TABLES
WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION';

PROMPT ---------------- Quarterly partition list ----------------
SELECT PARTITION_POSITION, PARTITION_NAME
FROM USER_TAB_PARTITIONS
WHERE TABLE_NAME = 'FACT_BANK_TRANSACTION'
ORDER BY PARTITION_POSITION;

PROMPT ---------------- Actual rows in quarterly partitions ----------------
SELECT COUNT(*) AS P_BEFORE_2025Q4_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_BEFORE_2025Q4);

SELECT COUNT(*) AS P_2025_Q4_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2025_Q4);

SELECT COUNT(*) AS P_2026_Q1_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2026_Q1);

SELECT COUNT(*) AS P_2026_Q2_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2026_Q2);

SELECT COUNT(*) AS P_2026_Q3_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2026_Q3);

SELECT COUNT(*) AS P_2026_Q4_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2026_Q4);

SELECT COUNT(*) AS P_2027_Q1_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2027_Q1);

SELECT COUNT(*) AS P_2027_Q2_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2027_Q2);

SELECT COUNT(*) AS P_2027_Q3_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2027_Q3);

SELECT COUNT(*) AS P_2027_Q4_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_2027_Q4);

SELECT COUNT(*) AS P_FUTURE_ROWS
FROM FACT_BANK_TRANSACTION PARTITION (P_FUTURE);

PROMPT ---------------- Final fact reconciliation ----------------
SELECT COUNT(*) AS FACT_ROWS,
       ROUND(NVL(SUM(TRANSACTION_AMOUNT), 0), 2) AS FACT_AMOUNT,
       MIN(TRANSACTION_DATE_KEY) AS MIN_DATE_KEY,
       MAX(TRANSACTION_DATE_KEY) AS MAX_DATE_KEY
FROM FACT_BANK_TRANSACTION;

PROMPT ============================================================
PROMPT 03_partitioning.sql completed.
PROMPT Expected: PARTITIONED = YES; 450 rows; amount = 340758.45.
PROMPT Preserve the execution log for the final report.
PROMPT ============================================================
