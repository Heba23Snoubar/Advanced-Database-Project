-- =====================================================================
-- PL/SQL part 2, items 5 and 6: audit log in JSON + query for account 1001
-- Oracle 11g (no native JSON functions: JSON is built with helper functions).
-- Run as HOMEWORKU, AFTER oracle/06_schema.sql.
-- Re-runnable.
-- =====================================================================

SET DEFINE OFF;
SET SERVEROUTPUT ON;

-- ---------------------------------------------------------------------
-- 1. JSON helper functions
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION FN_JSON_STR (p IN VARCHAR2) RETURN VARCHAR2 IS
    v VARCHAR2(32767);
BEGIN
    IF p IS NULL THEN RETURN 'null'; END IF;
    v := REPLACE(p, '\', '\\');
    v := REPLACE(v, '"', '\"');
    v := REPLACE(v, CHR(10), '\n');
    v := REPLACE(v, CHR(13), '\r');
    v := REPLACE(v, CHR(9),  '\t');
    RETURN '"' || v || '"';
END;
/

CREATE OR REPLACE FUNCTION FN_JSON_NUM (p IN NUMBER) RETURN VARCHAR2 IS
    s VARCHAR2(100);
BEGIN
    IF p IS NULL THEN RETURN 'null'; END IF;
    s := TO_CHAR(p, 'TM9', 'NLS_NUMERIC_CHARACTERS=''.,''');
    IF SUBSTR(s, 1, 1) = '.' THEN
        s := '0' || s;                       -- .5  -> 0.5
    ELSIF SUBSTR(s, 1, 2) = '-.' THEN
        s := '-0' || SUBSTR(s, 2);           -- -.5 -> -0.5
    END IF;
    RETURN s;
END;
/

CREATE OR REPLACE FUNCTION FN_JSON_DATE (p IN DATE) RETURN VARCHAR2 IS
BEGIN
    IF p IS NULL THEN RETURN 'null'; END IF;
    RETURN '"' || TO_CHAR(p, 'YYYY-MM-DD"T"HH24:MI:SS') || '"';
END;
/

CREATE OR REPLACE FUNCTION FN_JSON_TS (p IN TIMESTAMP) RETURN VARCHAR2 IS
BEGIN
    IF p IS NULL THEN RETURN 'null'; END IF;
    RETURN '"' || TO_CHAR(p, 'YYYY-MM-DD"T"HH24:MI:SS.FF3') || '"';
END;
/

-- ---------------------------------------------------------------------
-- 2. Audit table
-- ---------------------------------------------------------------------
BEGIN
    FOR T IN (SELECT TABLE_NAME FROM USER_TABLES WHERE TABLE_NAME = 'AUDIT_LOG') LOOP
        EXECUTE IMMEDIATE 'DROP TABLE AUDIT_LOG PURGE';
    END LOOP;
    FOR S IN (SELECT SEQUENCE_NAME FROM USER_SEQUENCES WHERE SEQUENCE_NAME = 'AUDIT_LOG_SEQ') LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE AUDIT_LOG_SEQ';
    END LOOP;
END;
/

CREATE SEQUENCE AUDIT_LOG_SEQ START WITH 1 INCREMENT BY 1 NOCACHE;

CREATE TABLE AUDIT_LOG (
    Audit_ID        NUMBER(12)    CONSTRAINT PK_AUDIT_LOG PRIMARY KEY,
    Table_Name      VARCHAR2(30)  NOT NULL,
    Operation_Type  VARCHAR2(10)  NOT NULL
                    CONSTRAINT CK_AUDIT_OP CHECK (Operation_Type IN ('INSERT','UPDATE','DELETE')),
    Record_ID       VARCHAR2(100),
    Operation_Time  TIMESTAMP     NOT NULL,
    DB_User         VARCHAR2(30)  NOT NULL,
    New_Values      CLOB,
    Old_Values      CLOB
);

CREATE INDEX IDX_AUDIT_TABLE_REC ON AUDIT_LOG (Table_Name, Record_ID);
CREATE INDEX IDX_AUDIT_TIME      ON AUDIT_LOG (Operation_Time);

CREATE OR REPLACE TRIGGER TRG_AUDIT_LOG_BI BEFORE INSERT ON AUDIT_LOG
FOR EACH ROW WHEN (NEW.Audit_ID IS NULL)
BEGIN :NEW.Audit_ID := AUDIT_LOG_SEQ.NEXTVAL; END;
/

-- The log itself must never be modified or deleted.
CREATE OR REPLACE TRIGGER TRG_AUDIT_LOG_PROTECT BEFORE UPDATE OR DELETE ON AUDIT_LOG
BEGIN
    RAISE_APPLICATION_ERROR(-20900, 'AUDIT_LOG is read-only: updates and deletes are not allowed.');
END;
/

-- ---------------------------------------------------------------------
-- 3. Generate one audit trigger per bank table (all 10 tables)
--    Each trigger stores: table, operation, primary key, time, DB account,
--    NEW values (INSERT/UPDATE) and OLD values (UPDATE/DELETE) as JSON.
-- ---------------------------------------------------------------------
DECLARE
    v_new   VARCHAR2(8000);
    v_old   VARCHAR2(8000);
    v_pkn   VARCHAR2(1000);
    v_pko   VARCHAR2(1000);
    v_fn    VARCHAR2(30);
    v_sql   VARCHAR2(32767);
    nl      CONSTANT VARCHAR2(1) := CHR(10);
BEGIN
    FOR t IN (SELECT TABLE_NAME FROM USER_TABLES
              WHERE TABLE_NAME IN ('BRANCH','EMPLOYEE','CUSTOMER','ACCOUNT','CUSTOMER_ACCOUNT',
                                   'EXTERNAL_CUSTOMER','CARD','BANK_TRANSACTION','LOAN','LOAN_PAYMENT')
              ORDER BY TABLE_NAME) LOOP

        v_new := NULL; v_old := NULL; v_pkn := NULL; v_pko := NULL;

        FOR c IN (SELECT COLUMN_NAME, DATA_TYPE FROM USER_TAB_COLUMNS
                  WHERE TABLE_NAME = t.TABLE_NAME ORDER BY COLUMN_ID) LOOP
            IF c.DATA_TYPE = 'NUMBER' THEN v_fn := 'FN_JSON_NUM(';
            ELSIF c.DATA_TYPE = 'DATE' THEN v_fn := 'FN_JSON_DATE(';
            ELSIF c.DATA_TYPE LIKE 'TIMESTAMP%' THEN v_fn := 'FN_JSON_TS(';
            ELSE v_fn := 'FN_JSON_STR(';
            END IF;

            IF v_new IS NOT NULL THEN
                v_new := v_new || q'[ || ',' || ]';
                v_old := v_old || q'[ || ',' || ]';
            END IF;
            v_new := v_new || q'['"]' || c.COLUMN_NAME || q'[":' || ]' || v_fn || ':NEW.' || c.COLUMN_NAME || ')';
            v_old := v_old || q'['"]' || c.COLUMN_NAME || q'[":' || ]' || v_fn || ':OLD.' || c.COLUMN_NAME || ')';
        END LOOP;

        FOR k IN (SELECT cc.COLUMN_NAME
                  FROM USER_CONSTRAINTS cn
                  JOIN USER_CONS_COLUMNS cc ON cc.CONSTRAINT_NAME = cn.CONSTRAINT_NAME
                  WHERE cn.TABLE_NAME = t.TABLE_NAME AND cn.CONSTRAINT_TYPE = 'P'
                  ORDER BY cc.POSITION) LOOP
            IF v_pkn IS NOT NULL THEN
                v_pkn := v_pkn || q'[ || '-' || ]';
                v_pko := v_pko || q'[ || '-' || ]';
            END IF;
            v_pkn := v_pkn || 'TO_CHAR(:NEW.' || k.COLUMN_NAME || ')';
            v_pko := v_pko || 'TO_CHAR(:OLD.' || k.COLUMN_NAME || ')';
        END LOOP;

        v_sql :=
            'CREATE OR REPLACE TRIGGER TRG_AUD_' || t.TABLE_NAME || nl ||
            'AFTER INSERT OR UPDATE OR DELETE ON ' || t.TABLE_NAME || nl ||
            'FOR EACH ROW' || nl ||
            'DECLARE' || nl ||
            '    v_op  VARCHAR2(10);' || nl ||
            '    v_id  VARCHAR2(100);' || nl ||
            '    v_new CLOB;' || nl ||
            '    v_old CLOB;' || nl ||
            'BEGIN' || nl ||
            '    IF INSERTING THEN v_op := ''INSERT'';' || nl ||
            '    ELSIF UPDATING THEN v_op := ''UPDATE'';' || nl ||
            '    ELSE v_op := ''DELETE'';' || nl ||
            '    END IF;' || nl ||
            '    IF DELETING THEN v_id := ' || v_pko || '; ELSE v_id := ' || v_pkn || '; END IF;' || nl ||
            '    IF NOT DELETING THEN v_new := ''{'' || ' || v_new || ' || ''}''; END IF;' || nl ||
            '    IF NOT INSERTING THEN v_old := ''{'' || ' || v_old || ' || ''}''; END IF;' || nl ||
            '    INSERT INTO AUDIT_LOG (Table_Name, Operation_Type, Record_ID, Operation_Time,' || nl ||
            '                           DB_User, New_Values, Old_Values)' || nl ||
            '    VALUES (''' || t.TABLE_NAME || ''', v_op, v_id, SYSTIMESTAMP,' || nl ||
            '            SYS_CONTEXT(''USERENV'', ''SESSION_USER''), v_new, v_old);' || nl ||
            'END;';

        EXECUTE IMMEDIATE v_sql;
        DBMS_OUTPUT.PUT_LINE('Audit trigger created for ' || t.TABLE_NAME);
    END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- 4. Practical example on ACCOUNT (account 1001)
--    Three modifications + one transaction, so the log has content.
-- ---------------------------------------------------------------------
UPDATE ACCOUNT SET Balance = Balance + 250 WHERE Account_ID = 1001;
COMMIT;

UPDATE ACCOUNT SET Account_Type = 'CURRENT' WHERE Account_ID = 1001;
COMMIT;

UPDATE ACCOUNT SET Balance = Balance - 100 WHERE Account_ID = 1001;
COMMIT;

INSERT INTO BANK_TRANSACTION (Transaction_Type, Amount, Description, Sender_Account_ID, Employee_ID)
VALUES ('DEPOSIT', 100, 'Audit demo deposit', 1001, (SELECT MIN(Employee_ID) FROM EMPLOYEE));
COMMIT;

-- ---------------------------------------------------------------------
-- 5. Item 6: all modifications on account 1001, newest first
-- ---------------------------------------------------------------------
SELECT Audit_ID,
       TO_CHAR(Operation_Time, 'YYYY-MM-DD HH24:MI:SS.FF3') AS Operation_Time,
       Operation_Type,
       DB_User,
       DBMS_LOB.SUBSTR(Old_Values, 400, 1) AS Old_Values,
       DBMS_LOB.SUBSTR(New_Values, 400, 1) AS New_Values
FROM   AUDIT_LOG
WHERE  Table_Name = 'ACCOUNT'
  AND  Record_ID  = '1001'
ORDER BY Operation_Time DESC, Audit_ID DESC;

-- Extended version: also the transactions that involve account 1001.
SELECT Audit_ID,
       TO_CHAR(Operation_Time, 'YYYY-MM-DD HH24:MI:SS.FF3') AS Operation_Time,
       Table_Name,
       Operation_Type,
       DB_User,
       DBMS_LOB.SUBSTR(New_Values, 400, 1) AS New_Values
FROM   AUDIT_LOG
WHERE  (Table_Name = 'ACCOUNT' AND Record_ID = '1001')
   OR  (Table_Name = 'BANK_TRANSACTION'
        AND (DBMS_LOB.INSTR(New_Values, '"SENDER_ACCOUNT_ID":1001,')   > 0
          OR DBMS_LOB.INSTR(New_Values, '"RECEIVER_ACCOUNT_ID":1001,') > 0))
ORDER BY Operation_Time DESC, Audit_ID DESC;
