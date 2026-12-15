-- Verification checklist. Run as HOMEWORKU, after 06_schema.sql and plsql/05_audit.sql.
-- Each query says what you should see.
SET DEFINE OFF;

-- 1) Invalid objects                         -> NO ROWS
SELECT OBJECT_NAME, OBJECT_TYPE FROM USER_OBJECTS WHERE STATUS = 'INVALID';

-- 2) Object counts   -> TABLE 11, SEQUENCE 10, TRIGGER 21 (9 PK + 10 audit + 2 audit-log), FUNCTION 5 (4 JSON + FN_RND)
SELECT OBJECT_TYPE, COUNT(*) AS TOTAL
FROM USER_OBJECTS
WHERE OBJECT_TYPE IN ('TABLE','SEQUENCE','TRIGGER','FUNCTION')
GROUP BY OBJECT_TYPE ORDER BY OBJECT_TYPE;

-- 3) Rows per table  -> BRANCH 8, EMPLOYEE 24, CUSTOMER 40, ACCOUNT 48, CUSTOMER_ACCOUNT 56,
--                       BANK_TRANSACTION 451 (450 + 1 demo), EXTERNAL_CUSTOMER 12; CARD/LOAN/LOAN_PAYMENT > 0
SELECT 'BRANCH' T, COUNT(*) N FROM BRANCH UNION ALL
SELECT 'EMPLOYEE', COUNT(*) FROM EMPLOYEE UNION ALL
SELECT 'CUSTOMER', COUNT(*) FROM CUSTOMER UNION ALL
SELECT 'ACCOUNT', COUNT(*) FROM ACCOUNT UNION ALL
SELECT 'CUSTOMER_ACCOUNT', COUNT(*) FROM CUSTOMER_ACCOUNT UNION ALL
SELECT 'CARD', COUNT(*) FROM CARD UNION ALL
SELECT 'EXTERNAL_CUSTOMER', COUNT(*) FROM EXTERNAL_CUSTOMER UNION ALL
SELECT 'BANK_TRANSACTION', COUNT(*) FROM BANK_TRANSACTION UNION ALL
SELECT 'LOAN', COUNT(*) FROM LOAN UNION ALL
SELECT 'LOAN_PAYMENT', COUNT(*) FROM LOAN_PAYMENT;

-- 4) First account id is 1001                -> 1001
SELECT MIN(Account_ID) FROM ACCOUNT;

-- 5) Joint accounts have shares adding to 100 -> NO ROWS
SELECT Account_ID, SUM(Ownership_Share) FROM CUSTOMER_ACCOUNT
GROUP BY Account_ID HAVING SUM(Ownership_Share) <> 100;

-- 6) Transaction conventions                 -> DEPOSIT/WITHDRAWAL: 0 receivers; TRANSFER: both kinds
SELECT Transaction_Type,
       COUNT(*) AS TOTAL,
       COUNT(Receiver_Account_ID) AS INTERNAL_TRANSFERS,
       COUNT(ECustomer_ID) AS EXTERNAL_TRANSFERS
FROM BANK_TRANSACTION GROUP BY Transaction_Type;

-- 7) Transactions spread over the 4 quarters of 2026 -> 4 rows
SELECT TO_CHAR(Transaction_Date, 'YYYY"-Q"Q') AS QUARTER, COUNT(*) AS TOTAL
FROM BANK_TRANSACTION
WHERE Transaction_Date >= TIMESTAMP '2026-01-01 00:00:00'
GROUP BY TO_CHAR(Transaction_Date, 'YYYY"-Q"Q') ORDER BY 1;

-- 8) Region and City extraction (needed by the data warehouse) -> 8 rows, nothing NULL
SELECT Branch_Code,
       TRIM(REGEXP_SUBSTR(Address, '[^,]+', 1, 1)) AS REGION,
       TRIM(REGEXP_SUBSTR(Address, '[^,]+', 1, 2)) AS CITY
FROM BRANCH ORDER BY Branch_ID;

-- 9) Loans: some payments late, with a late fee -> both PAID and LATE rows, fee only on LATE
SELECT Payment_Status, COUNT(*) AS TOTAL, COUNT(Late_Fee) AS WITH_FEE, ROUND(SUM(Late_Fee),2) AS TOTAL_FEES
FROM LOAN_PAYMENT GROUP BY Payment_Status;

-- 10) Audit triggers exist                   -> 10 rows, all ENABLED
SELECT TRIGGER_NAME, STATUS FROM USER_TRIGGERS WHERE TRIGGER_NAME LIKE 'TRG_AUD\_%' ESCAPE '\' ORDER BY 1;

-- 11) Audit captured the demo on account 1001 -> 3 UPDATE rows on ACCOUNT (+ more if PL/SQL triggers touch the balance)
SELECT Operation_Type, COUNT(*) FROM AUDIT_LOG
WHERE Table_Name = 'ACCOUNT' AND Record_ID = '1001' GROUP BY Operation_Type;

-- 12) JSON looks valid: copy one value into https://jsonlint.com
SELECT DBMS_LOB.SUBSTR(New_Values, 1000, 1) AS JSON_SAMPLE
FROM AUDIT_LOG WHERE Audit_ID = (SELECT MIN(Audit_ID) FROM AUDIT_LOG);

-- 13) The log is protected                   -> ORA-20900
-- DELETE FROM AUDIT_LOG;

-- 14) Constraints work (each must FAIL)      -> ORA-02290 / ORA-02291 / ORA-00001
-- UPDATE ACCOUNT SET Balance = -5 WHERE Account_ID = 1001;
-- INSERT INTO BANK_TRANSACTION (Transaction_Type, Amount, Sender_Account_ID) VALUES ('BONUS', 10, 1001);
-- INSERT INTO BANK_TRANSACTION (Transaction_Type, Amount, Sender_Account_ID, Receiver_Account_ID) VALUES ('DEPOSIT', 10, 1001, 1002);
-- INSERT INTO ACCOUNT (Account_Number, Account_Type, Opening_Date, Branch_ID) VALUES ('ACC00000001', 'SAVINGS', SYSDATE, 1);
