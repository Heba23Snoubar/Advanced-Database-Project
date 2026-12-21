-- Task 3: Financial transaction procedures.
-- Run as HOMEWORKU.
-- Procedures:
-- 1. P_DEPOSIT
-- 2. P_WITHDRAW
-- 3. P_TRANSFER
--
-- These procedures do not COMMIT.
-- The caller controls COMMIT or ROLLBACK.

CREATE OR REPLACE PROCEDURE P_DEPOSIT (
    P_ACCOUNT_ID IN NUMBER,
    P_AMOUNT     IN NUMBER,
    P_DESCRIPTION IN VARCHAR2 DEFAULT NULL
)
AS
    V_BALANCE NUMBER;
BEGIN
    SAVEPOINT SP_DEPOSIT;

    IF P_AMOUNT IS NULL OR P_AMOUNT <= 0 THEN
        RAISE_APPLICATION_ERROR(-20010, 'Amount must be greater than zero.');
    END IF;

    SELECT Balance
    INTO V_BALANCE
    FROM ACCOUNT
    WHERE Account_ID = P_ACCOUNT_ID
    FOR UPDATE;

    UPDATE ACCOUNT
    SET Balance = Balance + P_AMOUNT
    WHERE Account_ID = P_ACCOUNT_ID;

    INSERT INTO BANK_TRANSACTION (
        Transaction_Type,
        Amount,
        Description,
        Sender_Account_ID
    )
    VALUES (
        'DEPOSIT',
        P_AMOUNT,
        P_DESCRIPTION,
        P_ACCOUNT_ID
    );

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        ROLLBACK TO SP_DEPOSIT;
        RAISE_APPLICATION_ERROR(-20011, 'Account not found.');
    WHEN OTHERS THEN
        ROLLBACK TO SP_DEPOSIT;
        RAISE;
END;
/

CREATE OR REPLACE PROCEDURE P_WITHDRAW (
    P_ACCOUNT_ID IN NUMBER,
    P_AMOUNT     IN NUMBER,
    P_DESCRIPTION IN VARCHAR2 DEFAULT NULL
)
AS
    V_BALANCE NUMBER;
BEGIN
    SAVEPOINT SP_WITHDRAW;

    IF P_AMOUNT IS NULL OR P_AMOUNT <= 0 THEN
        RAISE_APPLICATION_ERROR(-20012, 'Amount must be greater than zero.');
    END IF;

    SELECT Balance
    INTO V_BALANCE
    FROM ACCOUNT
    WHERE Account_ID = P_ACCOUNT_ID
    FOR UPDATE;

    IF V_BALANCE < P_AMOUNT THEN
        RAISE_APPLICATION_ERROR(-20013, 'Insufficient account balance.');
    END IF;

    UPDATE ACCOUNT
    SET Balance = Balance - P_AMOUNT
    WHERE Account_ID = P_ACCOUNT_ID;

    INSERT INTO BANK_TRANSACTION (
        Transaction_Type,
        Amount,
        Description,
        Sender_Account_ID
    )
    VALUES (
        'WITHDRAWAL',
        P_AMOUNT,
        P_DESCRIPTION,
        P_ACCOUNT_ID
    );

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        ROLLBACK TO SP_WITHDRAW;
        RAISE_APPLICATION_ERROR(-20014, 'Account not found.');
    WHEN OTHERS THEN
        ROLLBACK TO SP_WITHDRAW;
        RAISE;
END;
/

CREATE OR REPLACE PROCEDURE P_TRANSFER (
    P_SENDER_ACCOUNT_ID   IN NUMBER,
    P_RECEIVER_ACCOUNT_ID IN NUMBER,
    P_AMOUNT              IN NUMBER,
    P_DESCRIPTION         IN VARCHAR2 DEFAULT NULL
)
AS
    V_SENDER_BALANCE NUMBER;
    V_ACCOUNT_ID     NUMBER;
    V_LOCKED_COUNT   NUMBER := 0;
BEGIN
    SAVEPOINT SP_TRANSFER;

    IF P_AMOUNT IS NULL OR P_AMOUNT <= 0 THEN
        RAISE_APPLICATION_ERROR(-20015, 'Amount must be greater than zero.');
    END IF;

    IF P_SENDER_ACCOUNT_ID = P_RECEIVER_ACCOUNT_ID THEN
        RAISE_APPLICATION_ERROR(-20016, 'Cannot transfer to the same account.');
    END IF;

    -- Lock both accounts in a consistent order.
    FOR R IN (
        SELECT Account_ID
        FROM ACCOUNT
        WHERE Account_ID IN (
            P_SENDER_ACCOUNT_ID,
            P_RECEIVER_ACCOUNT_ID
        )
        ORDER BY Account_ID
        FOR UPDATE
    )
    LOOP
        V_LOCKED_COUNT := V_LOCKED_COUNT + 1;
    END LOOP;

    IF V_LOCKED_COUNT <> 2 THEN
        RAISE_APPLICATION_ERROR(-20017, 'Sender or receiver account not found.');
    END IF;

    SELECT Balance
    INTO V_SENDER_BALANCE
    FROM ACCOUNT
    WHERE Account_ID = P_SENDER_ACCOUNT_ID;

    IF V_SENDER_BALANCE < P_AMOUNT THEN
        RAISE_APPLICATION_ERROR(-20018, 'Insufficient account balance.');
    END IF;

    UPDATE ACCOUNT
    SET Balance = Balance - P_AMOUNT
    WHERE Account_ID = P_SENDER_ACCOUNT_ID;

    UPDATE ACCOUNT
    SET Balance = Balance + P_AMOUNT
    WHERE Account_ID = P_RECEIVER_ACCOUNT_ID;

    INSERT INTO BANK_TRANSACTION (
        Transaction_Type,
        Amount,
        Description,
        Sender_Account_ID,
        Receiver_Account_ID
    )
    VALUES (
        'TRANSFER',
        P_AMOUNT,
        P_DESCRIPTION,
        P_SENDER_ACCOUNT_ID,
        P_RECEIVER_ACCOUNT_ID
    );

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK TO SP_TRANSFER;
        RAISE;
END;
/

-- Verify procedure compilation.
SELECT OBJECT_NAME, STATUS
FROM USER_OBJECTS
WHERE OBJECT_TYPE = 'PROCEDURE'
  AND OBJECT_NAME IN ('P_DEPOSIT', 'P_WITHDRAW', 'P_TRANSFER')
ORDER BY OBJECT_NAME;