-- =====================================================================
-- Task 9: Bank schema (System Management Bank) + sample data
-- Oracle 11g XE.  Run as HOMEWORKU (NOT as SYSTEM).
-- Requires: 02, 03a, 03, 06a already executed as SYSTEM.
-- Re-runnable: section 0 drops the previous objects first
-- (this also drops AUDIT_LOG, so re-run plsql/05_audit.sql afterwards).
-- Literal ERD: no extra columns.  BANK_TRANSACTION = ERD table "Transaction"
-- (TRANSACTION is a reserved word).  Branch.Address format is fixed:
--     'Region, City, Street'
-- so Region/City can be extracted by REGEXP_SUBSTR in the data warehouse.
-- =====================================================================

SET DEFINE OFF;
SET SERVEROUTPUT ON;

-- ---------------------------------------------------------------------
-- 0. Clean up previous run
-- ---------------------------------------------------------------------
BEGIN
    FOR T IN (SELECT TABLE_NAME FROM USER_TABLES
              WHERE TABLE_NAME IN ('LOAN_PAYMENT','LOAN','BANK_TRANSACTION','CARD',
                                   'EXTERNAL_CUSTOMER','CUSTOMER_ACCOUNT','ACCOUNT',
                                   'EMPLOYEE','CUSTOMER','BRANCH','AUDIT_LOG')) LOOP
        EXECUTE IMMEDIATE 'DROP TABLE ' || T.TABLE_NAME || ' CASCADE CONSTRAINTS PURGE';
    END LOOP;
    FOR S IN (SELECT SEQUENCE_NAME FROM USER_SEQUENCES
              WHERE SEQUENCE_NAME IN ('BRANCH_SEQ','EMPLOYEE_SEQ','CUSTOMER_SEQ','ACCOUNT_SEQ',
                                      'CARD_SEQ','EXT_CUSTOMER_SEQ','TRANSACTION_SEQ',
                                      'LOAN_SEQ','PAYMENT_SEQ','AUDIT_LOG_SEQ')) LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE ' || S.SEQUENCE_NAME;
    END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- 1. Sequences (Oracle 11g has no IDENTITY columns)
-- ---------------------------------------------------------------------
CREATE SEQUENCE BRANCH_SEQ       START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE EMPLOYEE_SEQ     START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE CUSTOMER_SEQ     START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE ACCOUNT_SEQ      START WITH 1001 INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE CARD_SEQ         START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE EXT_CUSTOMER_SEQ START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE TRANSACTION_SEQ  START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE LOAN_SEQ         START WITH 1    INCREMENT BY 1 NOCACHE;
CREATE SEQUENCE PAYMENT_SEQ      START WITH 1    INCREMENT BY 1 NOCACHE;

-- ---------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------
CREATE TABLE BRANCH (
    Branch_ID    NUMBER(10)    CONSTRAINT PK_BRANCH PRIMARY KEY,
    Branch_Code  VARCHAR2(20)  NOT NULL CONSTRAINT UQ_BRANCH_CODE UNIQUE,
    Address      VARCHAR2(200) NOT NULL,
    Phone        VARCHAR2(20)
);

CREATE TABLE EMPLOYEE (
    Employee_ID  NUMBER(10)    CONSTRAINT PK_EMPLOYEE PRIMARY KEY,
    First_Name   VARCHAR2(50)  NOT NULL,
    Last_Name    VARCHAR2(50)  NOT NULL,
    Position     VARCHAR2(50),
    Branch_ID    NUMBER(10)    NOT NULL
                 CONSTRAINT FK_EMPLOYEE_BRANCH REFERENCES BRANCH (Branch_ID)
);

CREATE TABLE CUSTOMER (
    Customer_ID    NUMBER(10)    CONSTRAINT PK_CUSTOMER PRIMARY KEY,
    First_Name     VARCHAR2(50)  NOT NULL,
    Last_Name      VARCHAR2(50)  NOT NULL,
    Date_of_Birth  DATE          NOT NULL,
    Address        VARCHAR2(200),
    Phone          VARCHAR2(20),
    Email          VARCHAR2(100) CONSTRAINT UQ_CUSTOMER_EMAIL UNIQUE
);

CREATE TABLE ACCOUNT (
    Account_ID      NUMBER(10)    CONSTRAINT PK_ACCOUNT PRIMARY KEY,
    Account_Number  VARCHAR2(30)  NOT NULL CONSTRAINT UQ_ACCOUNT_NUMBER UNIQUE,
    Account_Type    VARCHAR2(20)  NOT NULL
                    CONSTRAINT CK_ACCOUNT_TYPE CHECK (Account_Type IN ('SAVINGS','CURRENT','BUSINESS')),
    Balance         NUMBER(15,2)  DEFAULT 0 NOT NULL
                    CONSTRAINT CK_ACCOUNT_BALANCE CHECK (Balance >= 0),
    Opening_Date    DATE          NOT NULL,
    Branch_ID       NUMBER(10)    NOT NULL
                    CONSTRAINT FK_ACCOUNT_BRANCH REFERENCES BRANCH (Branch_ID)
);

CREATE TABLE CUSTOMER_ACCOUNT (
    Customer_ID      NUMBER(10) NOT NULL
                     CONSTRAINT FK_CA_CUSTOMER REFERENCES CUSTOMER (Customer_ID),
    Account_ID       NUMBER(10) NOT NULL
                     CONSTRAINT FK_CA_ACCOUNT REFERENCES ACCOUNT (Account_ID),
    Ownership_Share  NUMBER(5,2) NOT NULL
                     CONSTRAINT CK_CA_SHARE CHECK (Ownership_Share > 0 AND Ownership_Share <= 100),
    CONSTRAINT PK_CUSTOMER_ACCOUNT PRIMARY KEY (Customer_ID, Account_ID)
);

CREATE TABLE EXTERNAL_CUSTOMER (
    ECustomer_ID    NUMBER(10)    CONSTRAINT PK_EXTERNAL_CUSTOMER PRIMARY KEY,
    First_Name      VARCHAR2(50)  NOT NULL,
    Last_Name       VARCHAR2(50)  NOT NULL,
    Bank_Name       VARCHAR2(100) NOT NULL,
    IBAN_Number     VARCHAR2(34)  CONSTRAINT UQ_EXT_IBAN UNIQUE,
    Account_Number  VARCHAR2(30)
);

CREATE TABLE CARD (
    Card_ID          NUMBER(10)   CONSTRAINT PK_CARD PRIMARY KEY,
    Card_Number      VARCHAR2(19) NOT NULL CONSTRAINT UQ_CARD_NUMBER UNIQUE,
    Card_Type        VARCHAR2(20) NOT NULL
                     CONSTRAINT CK_CARD_TYPE CHECK (Card_Type IN ('DEBIT','CREDIT')),
    Expiration_Date  DATE         NOT NULL,
    CVV_Code         VARCHAR2(4)  NOT NULL,
    Issue_Date       DATE         NOT NULL,
    Card_Status      VARCHAR2(20) NOT NULL
                     CONSTRAINT CK_CARD_STATUS CHECK (Card_Status IN ('ACTIVE','BLOCKED','EXPIRED')),
    Account_ID       NUMBER(10)   NOT NULL
                     CONSTRAINT FK_CARD_ACCOUNT REFERENCES ACCOUNT (Account_ID),
    Customer_ID      NUMBER(10)   NOT NULL
                     CONSTRAINT FK_CARD_CUSTOMER REFERENCES CUSTOMER (Customer_ID),
    CONSTRAINT CK_CARD_DATES CHECK (Expiration_Date > Issue_Date)
);

-- Conventions (see docs/data_dictionary.md):
--   DEPOSIT / WITHDRAWAL : Sender = the account, Receiver and ECustomer = NULL
--   TRANSFER internal    : Sender -> Receiver (different accounts)
--   TRANSFER external    : Sender -> ECustomer, Receiver = NULL
CREATE TABLE BANK_TRANSACTION (
    Transaction_ID NUMBER(10) CONSTRAINT PK_BANK_TRANSACTION PRIMARY KEY,

    Transaction_Date TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,

    Transaction_Type VARCHAR2(20) NOT NULL
        CONSTRAINT CK_TRX_TYPE
        CHECK (Transaction_Type IN ('WITHDRAWAL','TRANSFER','DEPOSIT')),

    Amount NUMBER(15,2) NOT NULL
        CONSTRAINT CK_TRX_AMOUNT CHECK (Amount > 0),

    Description VARCHAR2(200),

    Sender_Account_ID NUMBER(10) NOT NULL
        CONSTRAINT FK_TRX_SENDER REFERENCES ACCOUNT (Account_ID),

    Receiver_Account_ID NUMBER(10)
        CONSTRAINT FK_TRX_RECEIVER REFERENCES ACCOUNT (Account_ID),

    ECustomer_ID NUMBER(10)
        CONSTRAINT FK_TRX_ECUSTOMER REFERENCES EXTERNAL_CUSTOMER (ECustomer_ID),

    Card_ID NUMBER(10)
        CONSTRAINT FK_TRX_CARD REFERENCES CARD (Card_ID),

    Employee_ID NUMBER(10)
        CONSTRAINT FK_TRX_EMPLOYEE REFERENCES EMPLOYEE (Employee_ID),

    CONSTRAINT CK_TRX_TARGET CHECK (
        (
            Transaction_Type = 'TRANSFER'
            AND (
                (Receiver_Account_ID IS NOT NULL AND ECustomer_ID IS NULL)
                OR
                (Receiver_Account_ID IS NULL AND ECustomer_ID IS NOT NULL)
            )
        )
        OR
        (
            Transaction_Type IN ('DEPOSIT', 'WITHDRAWAL')
            AND Receiver_Account_ID IS NULL
            AND ECustomer_ID IS NULL
        )
    ),

    CONSTRAINT CK_TRX_NOT_SELF CHECK (
        Receiver_Account_ID IS NULL
        OR Receiver_Account_ID <> Sender_Account_ID
    )
);

CREATE TABLE LOAN (
    Loan_ID           NUMBER(10)   CONSTRAINT PK_LOAN PRIMARY KEY,
    Loan_Amount       NUMBER(15,2) NOT NULL CONSTRAINT CK_LOAN_AMOUNT CHECK (Loan_Amount > 0),
    Interest_Rate     NUMBER(5,2)  NOT NULL CONSTRAINT CK_LOAN_RATE CHECK (Interest_Rate >= 0 AND Interest_Rate <= 100),
    Term              NUMBER(4)    NOT NULL CONSTRAINT CK_LOAN_TERM CHECK (Term > 0),
    Application_Date  DATE         NOT NULL,
    Approval_Status   VARCHAR2(20) NOT NULL
                      CONSTRAINT CK_LOAN_STATUS CHECK (Approval_Status IN ('PENDING','APPROVED','REJECTED')),
    Customer_ID       NUMBER(10)   NOT NULL
                      CONSTRAINT FK_LOAN_CUSTOMER REFERENCES CUSTOMER (Customer_ID)
);

CREATE TABLE LOAN_PAYMENT (
    Payment_ID            NUMBER(10)   CONSTRAINT PK_LOAN_PAYMENT PRIMARY KEY,
    Loan_ID               NUMBER(10)   NOT NULL
                          CONSTRAINT FK_LP_LOAN REFERENCES LOAN (Loan_ID),
    Customer_ID           NUMBER(10)   NOT NULL
                          CONSTRAINT FK_LP_CUSTOMER REFERENCES CUSTOMER (Customer_ID),
    Account_ID            NUMBER(10)   NOT NULL
                          CONSTRAINT FK_LP_ACCOUNT REFERENCES ACCOUNT (Account_ID),
    Payment_Date          DATE         NOT NULL,
    Payment_Amount        NUMBER(15,2) NOT NULL CONSTRAINT CK_LP_AMOUNT CHECK (Payment_Amount > 0),
    Remaining_Balance     NUMBER(15,2) NOT NULL CONSTRAINT CK_LP_REMAINING CHECK (Remaining_Balance >= 0),
    Payment_Status        VARCHAR2(20) NOT NULL
                          CONSTRAINT CK_LP_STATUS CHECK (Payment_Status IN ('PAID','LATE','PENDING')),
    Late_Fee              NUMBER(15,2),
    Account_Cut_Off_Date  DATE
);

-- ---------------------------------------------------------------------
-- 3. Indexes on foreign keys / frequent filters
-- ---------------------------------------------------------------------
CREATE INDEX IDX_EMPLOYEE_BRANCH ON EMPLOYEE (Branch_ID);
CREATE INDEX IDX_ACCOUNT_BRANCH  ON ACCOUNT (Branch_ID);
CREATE INDEX IDX_CA_ACCOUNT      ON CUSTOMER_ACCOUNT (Account_ID);
CREATE INDEX IDX_CARD_ACCOUNT    ON CARD (Account_ID);
CREATE INDEX IDX_CARD_CUSTOMER   ON CARD (Customer_ID);
CREATE INDEX IDX_TRX_SENDER      ON BANK_TRANSACTION (Sender_Account_ID);
CREATE INDEX IDX_TRX_RECEIVER    ON BANK_TRANSACTION (Receiver_Account_ID);
CREATE INDEX IDX_TRX_DATE        ON BANK_TRANSACTION (Transaction_Date);
CREATE INDEX IDX_LOAN_CUSTOMER   ON LOAN (Customer_ID);
CREATE INDEX IDX_LP_LOAN         ON LOAN_PAYMENT (Loan_ID);
CREATE INDEX IDX_LP_CUSTOMER     ON LOAN_PAYMENT (Customer_ID);
CREATE INDEX IDX_LP_ACCOUNT      ON LOAN_PAYMENT (Account_ID);

-- ---------------------------------------------------------------------
-- 4. Primary-key triggers (sequence-based auto numbering)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER TRG_BRANCH_BI BEFORE INSERT ON BRANCH
FOR EACH ROW WHEN (NEW.Branch_ID IS NULL)
BEGIN :NEW.Branch_ID := BRANCH_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_EMPLOYEE_BI BEFORE INSERT ON EMPLOYEE
FOR EACH ROW WHEN (NEW.Employee_ID IS NULL)
BEGIN :NEW.Employee_ID := EMPLOYEE_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_CUSTOMER_BI BEFORE INSERT ON CUSTOMER
FOR EACH ROW WHEN (NEW.Customer_ID IS NULL)
BEGIN :NEW.Customer_ID := CUSTOMER_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_ACCOUNT_BI BEFORE INSERT ON ACCOUNT
FOR EACH ROW WHEN (NEW.Account_ID IS NULL)
BEGIN :NEW.Account_ID := ACCOUNT_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_EXT_CUSTOMER_BI BEFORE INSERT ON EXTERNAL_CUSTOMER
FOR EACH ROW WHEN (NEW.ECustomer_ID IS NULL)
BEGIN :NEW.ECustomer_ID := EXT_CUSTOMER_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_CARD_BI BEFORE INSERT ON CARD
FOR EACH ROW WHEN (NEW.Card_ID IS NULL)
BEGIN :NEW.Card_ID := CARD_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_TRANSACTION_BI BEFORE INSERT ON BANK_TRANSACTION
FOR EACH ROW WHEN (NEW.Transaction_ID IS NULL)
BEGIN :NEW.Transaction_ID := TRANSACTION_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_LOAN_BI BEFORE INSERT ON LOAN
FOR EACH ROW WHEN (NEW.Loan_ID IS NULL)
BEGIN :NEW.Loan_ID := LOAN_SEQ.NEXTVAL; END;
/
CREATE OR REPLACE TRIGGER TRG_PAYMENT_BI BEFORE INSERT ON LOAN_PAYMENT
FOR EACH ROW WHEN (NEW.Payment_ID IS NULL)
BEGIN :NEW.Payment_ID := PAYMENT_SEQ.NEXTVAL; END;
/

-- ---------------------------------------------------------------------
-- 5. Sample data (deterministic: DBMS_RANDOM seeded)
--    8 branches, 24 employees, 40 customers, 48 accounts (8 joint),
--    ~28 cards, 12 external customers, 450 transactions (Oct 2025 - Dec 2026),
--    25 loans with monthly payments (some late, with late fees).
--    Account 1001 is the first account (used by the audit query).
-- ---------------------------------------------------------------------

-- Helper used only by the sample-data block: random integer in [lo, hi].
CREATE OR REPLACE FUNCTION FN_RND (p_lo IN NUMBER, p_hi IN NUMBER) RETURN NUMBER IS
BEGIN
    RETURN TRUNC(DBMS_RANDOM.VALUE(p_lo, p_hi + 1));
END;
/

DECLARE
    TYPE t_str IS TABLE OF VARCHAR2(60);
    TYPE t_int IS TABLE OF PLS_INTEGER INDEX BY PLS_INTEGER;

    v_cities  t_str := t_str('Damascus','Daraa','As-Suwayda','Homs','Hama','Latakia','Tartous','Aleppo');
    v_regions t_str := t_str('Southern Region','Southern Region','Southern Region',
                             'Central Region','Central Region',
                             'Coastal Region','Coastal Region','Northern Region');
    v_first   t_str := t_str('Ahmad','Omar','Khaled','Mahmoud','Yusuf','Samer','Bassel','Rami','Hadi','Tariq',
                             'Layla','Sara','Noor','Rana','Dina','Maya','Lina','Hala','Reem','Salma');
    v_last    t_str := t_str('Haddad','Khoury','Nasser','Darwish','Suleiman','Ibrahim','Mansour','Aziz','Saleh','Hamdan');
    v_pos     t_str := t_str('Branch Manager','Teller','Loan Officer');
    v_banks   t_str := t_str('Central Trust Bank','Orient Commercial Bank','Levant Savings Bank','Al-Noor Bank');
    v_types   t_str := t_str('SAVINGS','CURRENT','BUSINESS');

    c_today   CONSTANT DATE := DATE '2026-12-10';
    c_cust    CONSTANT PLS_INTEGER := 40;
    c_ext     CONSTANT PLS_INTEGER := 12;
    c_trx     CONSTANT PLS_INTEGER := 450;
    c_loans   CONSTANT PLS_INTEGER := 25;

    emp_first  t_int;   -- first employee id of each branch (3 consecutive ids)
    a_id       t_int;   -- account ids (by counter)
    a_branch   t_int;   -- branch of each account
    cust_id    t_int;
    cust_acct  t_int;   -- primary account of each customer
    cust_age   t_int;
    cust_card  t_int;   -- 1 if the customer has a card
    acard      t_int;   -- account_id -> card_id
    e_id       t_int;

    v_b PLS_INTEGER; v_id PLS_INTEGER; v_k PLS_INTEGER; v_k2 PLS_INTEGER;
    v_cnt PLS_INTEGER := 0;
    v_s1 VARCHAR2(200); v_s2 VARCHAR2(200); v_s3 VARCHAR2(200); v_s4 VARCHAR2(200);
    v_dob DATE; v_issue DATE; v_exp DATE; v_status VARCHAR2(20);
    v_acct PLS_INTEGER; v_branch PLS_INTEGER; v_card PLS_INTEGER; v_emp PLS_INTEGER;
    v_recv PLS_INTEGER; v_ext PLS_INTEGER; v_type VARCHAR2(20); v_desc VARCHAR2(200);
    v_r PLS_INTEGER; v_amt NUMBER; v_ts TIMESTAMP; v_bal NUMBER; v_open DATE;
    v_ci PLS_INTEGER; v_loan PLS_INTEGER; v_term PLS_INTEGER; v_rate NUMBER; v_amount NUMBER;
    v_app DATE; v_lstatus VARCHAR2(20); v_total NUMBER; v_inst NUMBER;
    v_due DATE; v_pdate DATE; v_pstatus VARCHAR2(20); v_fee NUMBER; v_rem NUMBER; v_plate NUMBER;
BEGIN
    DBMS_RANDOM.SEED(2026);

    -- Branches (Address format: 'Region, City, Street')
    FOR i IN 1 .. 8 LOOP
        v_s1 := v_regions(i) || ', ' || v_cities(i) || ', Main Street ' || i;
        INSERT INTO BRANCH (Branch_Code, Address, Phone)
        VALUES ('BR-' || LPAD(i, 3, '0'), v_s1, '011-555-' || LPAD(i * 111, 4, '0'));
    END LOOP;

    -- Employees: 3 per branch
    FOR b IN 1 .. 8 LOOP
        FOR j IN 1 .. 3 LOOP
            v_s1 := v_first(FN_RND(1,20));
            v_s2 := v_last(FN_RND(1,10));
            v_s3 := v_pos(j);
            INSERT INTO EMPLOYEE (First_Name, Last_Name, Position, Branch_ID)
            VALUES (v_s1, v_s2, v_s3, b)
            RETURNING Employee_ID INTO v_id;
            IF j = 1 THEN emp_first(b) := v_id; END IF;
        END LOOP;
    END LOOP;

    -- Customers, one primary account each
    FOR i IN 1 .. c_cust LOOP
        v_s1  := v_first(FN_RND(1,20));
        v_s2  := v_last(FN_RND(1,10));
        v_dob := DATE '1958-01-01' + FN_RND(0, 17000);
        v_b   := FN_RND(1,8);
        v_s3  := v_cities(v_b) || ', Street ' || FN_RND(1,60);
        v_s4  := '09' || TO_CHAR(FN_RND(10000000, 99999999));
        INSERT INTO CUSTOMER (First_Name, Last_Name, Date_of_Birth, Address, Phone, Email)
        VALUES (v_s1, v_s2, v_dob, v_s3, v_s4,
                LOWER(v_s1) || '.' || LOWER(v_s2) || i || '@mail.example')
        RETURNING Customer_ID INTO v_id;
        cust_id(i)  := v_id;
        cust_age(i) := TRUNC(MONTHS_BETWEEN(c_today, v_dob) / 12);

        v_b    := FN_RND(1,8);
        v_s1   := v_types(FN_RND(1,3));
        v_bal  := ROUND(DBMS_RANDOM.VALUE(500, 60000), 2);
        v_open := DATE '2015-01-01' + FN_RND(0, 3900);
        INSERT INTO ACCOUNT (Account_Number, Account_Type, Balance, Opening_Date, Branch_ID)
        VALUES ('ACC' || LPAD(i, 8, '0'), v_s1, v_bal, v_open, v_b)
        RETURNING Account_ID INTO v_id;
        v_cnt := v_cnt + 1;
        a_id(v_cnt) := v_id;  a_branch(v_cnt) := v_b;  cust_acct(i) := v_id;
        INSERT INTO CUSTOMER_ACCOUNT (Customer_ID, Account_ID, Ownership_Share)
        VALUES (cust_id(i), v_id, 100);
    END LOOP;

    -- 8 joint accounts (customer j and customer j+20, 60/40)
    FOR j IN 1 .. 8 LOOP
        v_b    := FN_RND(1,8);
        v_s1   := v_types(FN_RND(1,2));
        v_bal  := ROUND(DBMS_RANDOM.VALUE(2000, 80000), 2);
        v_open := DATE '2015-01-01' + FN_RND(0, 3900);
        INSERT INTO ACCOUNT (Account_Number, Account_Type, Balance, Opening_Date, Branch_ID)
        VALUES ('ACC' || LPAD(100 + j, 8, '0'), v_s1, v_bal, v_open, v_b)
        RETURNING Account_ID INTO v_id;
        v_cnt := v_cnt + 1;
        a_id(v_cnt) := v_id;  a_branch(v_cnt) := v_b;
        INSERT INTO CUSTOMER_ACCOUNT (Customer_ID, Account_ID, Ownership_Share)
        VALUES (cust_id(j), v_id, 60);
        INSERT INTO CUSTOMER_ACCOUNT (Customer_ID, Account_ID, Ownership_Share)
        VALUES (cust_id(j + 20), v_id, 40);
    END LOOP;

    -- Cards: ~70% of customers, on their primary account
    FOR i IN 1 .. c_cust LOOP
        cust_card(i) := 0;
        IF FN_RND(1,10) <= 7 THEN
            v_issue := DATE '2019-01-01' + FN_RND(0, 2400);
            v_exp   := ADD_MONTHS(v_issue, 60);
            IF v_exp < c_today THEN v_status := 'EXPIRED';
            ELSIF FN_RND(1,10) = 1 THEN v_status := 'BLOCKED';
            ELSE v_status := 'ACTIVE';
            END IF;
            IF FN_RND(1,4) = 1 THEN v_s1 := 'CREDIT'; ELSE v_s1 := 'DEBIT'; END IF;
            v_s2 := LPAD(FN_RND(0,999), 3, '0');
            INSERT INTO CARD (Card_Number, Card_Type, Expiration_Date, CVV_Code, Issue_Date,
                              Card_Status, Account_ID, Customer_ID)
            VALUES ('4000' || LPAD(i, 12, '0'), v_s1, v_exp, v_s2, v_issue, v_status,
                    cust_acct(i), cust_id(i))
            RETURNING Card_ID INTO v_id;
            acard(cust_acct(i)) := v_id;
            cust_card(i) := 1;
        END IF;
    END LOOP;

    -- External customers
    FOR i IN 1 .. c_ext LOOP
        v_s1 := v_first(FN_RND(1,20));
        v_s2 := v_last(FN_RND(1,10));
        v_s3 := v_banks(FN_RND(1,4));
        INSERT INTO EXTERNAL_CUSTOMER (First_Name, Last_Name, Bank_Name, IBAN_Number, Account_Number)
        VALUES (v_s1, v_s2, v_s3,
                'SY' || TO_CHAR(10 + i) || LPAD(i, 20, '0'),
                'EXT' || LPAD(i, 8, '0'))
        RETURNING ECustomer_ID INTO v_id;
        e_id(i) := v_id;
    END LOOP;

    -- Transactions
    FOR i IN 1 .. c_trx LOOP
        v_k      := FN_RND(1, v_cnt);
        v_acct   := a_id(v_k);
        v_branch := a_branch(v_k);
        v_ts     := TIMESTAMP '2025-10-01 08:00:00'
                    + NUMTODSINTERVAL(DBMS_RANDOM.VALUE(0, 435), 'DAY');
        v_amt    := ROUND(DBMS_RANDOM.VALUE(20, 1500), 2);
        v_recv   := NULL;  v_ext := NULL;
        v_r      := FN_RND(1,100);
        IF v_r <= 35 THEN
            v_type := 'DEPOSIT';    v_desc := 'Cash deposit';
        ELSIF v_r <= 70 THEN
            v_type := 'WITHDRAWAL'; v_desc := 'Cash withdrawal';
        ELSE
            v_type := 'TRANSFER';
            IF FN_RND(1,10) <= 7 THEN
                v_k2 := FN_RND(1, v_cnt);
                IF v_k2 = v_k THEN v_k2 := MOD(v_k, v_cnt) + 1; END IF;
                v_recv := a_id(v_k2);
                v_desc := 'Internal transfer';
            ELSE
                v_ext  := e_id(FN_RND(1, c_ext));
                v_desc := 'Transfer to external customer';
            END IF;
        END IF;
        -- via card (ATM, no employee) or via an employee of the account's branch
        IF acard.EXISTS(v_acct) AND FN_RND(1,10) <= 5 THEN
            v_card := acard(v_acct);  v_emp := NULL;
        ELSE
            v_card := NULL;           v_emp := emp_first(v_branch) + FN_RND(0,2);
        END IF;
        INSERT INTO BANK_TRANSACTION (Transaction_Date, Transaction_Type, Amount, Description,
                                      Sender_Account_ID, Receiver_Account_ID, ECustomer_ID,
                                      Card_ID, Employee_ID)
        VALUES (v_ts, v_type, v_amt, v_desc, v_acct, v_recv, v_ext, v_card, v_emp);
    END LOOP;

    -- Loans and their monthly payments
    FOR i IN 1 .. c_loans LOOP
        v_ci     := MOD(i * 3, c_cust) + 1;          -- 25 distinct customers
        v_amount := FN_RND(20, 500) * 100;           -- 2000 .. 50000
        v_rate   := ROUND(DBMS_RANDOM.VALUE(5, 12), 2);
        v_term   := 12 * FN_RND(1, 4);               -- 12, 24, 36, 48 months
        v_app    := DATE '2025-01-01' + FN_RND(0, 540);
        v_r      := FN_RND(1,10);
        IF v_r = 1 THEN v_lstatus := 'PENDING';
        ELSIF v_r = 2 THEN v_lstatus := 'REJECTED';
        ELSE v_lstatus := 'APPROVED';
        END IF;
        INSERT INTO LOAN (Loan_Amount, Interest_Rate, Term, Application_Date, Approval_Status, Customer_ID)
        VALUES (v_amount, v_rate, v_term, v_app, v_lstatus, cust_id(v_ci))
        RETURNING Loan_ID INTO v_loan;

        IF v_lstatus = 'APPROVED' THEN
            v_total := v_amount * (1 + v_rate / 100 * v_term / 12);
            v_inst  := ROUND(v_total / v_term, 2);
            -- late probability: higher for young customers and customers without a card
            v_plate := 0.10;
            IF cust_age(v_ci) < 30 THEN v_plate := v_plate + 0.25; END IF;
            IF cust_card(v_ci) = 0 THEN v_plate := v_plate + 0.15; END IF;

            FOR k IN 1 .. v_term LOOP
                v_due := ADD_MONTHS(v_app, k);
                EXIT WHEN v_due > c_today;
                IF DBMS_RANDOM.VALUE(0, 1) < v_plate THEN
                    v_pstatus := 'LATE';
                    v_pdate   := LEAST(v_due + FN_RND(3, 25), c_today);
                    v_fee     := ROUND(v_inst * 0.05, 2);
                ELSE
                    v_pstatus := 'PAID';
                    v_pdate   := v_due;
                    v_fee     := NULL;
                END IF;
                v_rem := GREATEST(ROUND(v_total - k * v_inst, 2), 0);
                INSERT INTO LOAN_PAYMENT (Loan_ID, Customer_ID, Account_ID, Payment_Date, Payment_Amount,
                                          Remaining_Balance, Payment_Status, Late_Fee, Account_Cut_Off_Date)
                VALUES (v_loan, cust_id(v_ci), cust_acct(v_ci), v_pdate, v_inst,
                        v_rem, v_pstatus, v_fee, v_due);
            END LOOP;
        END IF;
    END LOOP;

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Sample data loaded.');
END;
/

-- ---------------------------------------------------------------------
-- 6. Quick check (row counts)
-- ---------------------------------------------------------------------
SELECT 'BRANCH' AS TABLE_NAME, COUNT(*) AS ROWS_COUNT FROM BRANCH
UNION ALL SELECT 'EMPLOYEE',          COUNT(*) FROM EMPLOYEE
UNION ALL SELECT 'CUSTOMER',          COUNT(*) FROM CUSTOMER
UNION ALL SELECT 'ACCOUNT',           COUNT(*) FROM ACCOUNT
UNION ALL SELECT 'CUSTOMER_ACCOUNT',  COUNT(*) FROM CUSTOMER_ACCOUNT
UNION ALL SELECT 'CARD',              COUNT(*) FROM CARD
UNION ALL SELECT 'EXTERNAL_CUSTOMER', COUNT(*) FROM EXTERNAL_CUSTOMER
UNION ALL SELECT 'BANK_TRANSACTION',  COUNT(*) FROM BANK_TRANSACTION
UNION ALL SELECT 'LOAN',              COUNT(*) FROM LOAN
UNION ALL SELECT 'LOAN_PAYMENT',      COUNT(*) FROM LOAN_PAYMENT;
