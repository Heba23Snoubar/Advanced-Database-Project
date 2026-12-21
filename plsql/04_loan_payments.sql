-- Task 4: Record a new loan payment.
-- Calculate the remaining loan balance dynamically.
-- Deduct the installment from the customer's bank account.
-- Run as HOMEWORKU.
--
-- The procedure does not COMMIT.
-- The caller controls COMMIT or ROLLBACK.

CREATE OR REPLACE PROCEDURE P_RECORD_LOAN_PAYMENT (
    P_LOAN_ID    IN NUMBER,
    P_ACCOUNT_ID IN NUMBER
)
AS
    V_CUSTOMER_ID       NUMBER;
    V_LOAN_AMOUNT       NUMBER;
    V_INTEREST_RATE     NUMBER;
    V_TERM              NUMBER;
    V_TOTAL_DUE         NUMBER;
    V_PAID_AMOUNT       NUMBER;
    V_REMAINING_BALANCE NUMBER;
    V_INSTALLMENT       NUMBER;
    V_ACCOUNT_BALANCE   NUMBER;
    V_ACCOUNT_COUNT     NUMBER;
BEGIN
    SAVEPOINT SP_LOAN_PAYMENT;

    -- Lock the loan and retrieve its details.
    SELECT Customer_ID,
           Loan_Amount,
           Interest_Rate,
           Term
    INTO V_CUSTOMER_ID,
         V_LOAN_AMOUNT,
         V_INTEREST_RATE,
         V_TERM
    FROM LOAN
    WHERE Loan_ID = P_LOAN_ID
      AND Approval_Status = 'APPROVED'
    FOR UPDATE;

    IF V_TERM <= 0 THEN
        RAISE_APPLICATION_ERROR(-20020, 'Invalid loan term.');
    END IF;

    -- Verify that the account belongs to the loan customer.
    SELECT COUNT(*)
    INTO V_ACCOUNT_COUNT
    FROM CUSTOMER_ACCOUNT
    WHERE Customer_ID = V_CUSTOMER_ID
      AND Account_ID = P_ACCOUNT_ID;

    IF V_ACCOUNT_COUNT = 0 THEN
        RAISE_APPLICATION_ERROR(
            -20021,
            'The selected account does not belong to the loan customer.'
        );
    END IF;

    -- Calculate the total loan amount including simple interest.
    V_TOTAL_DUE :=
        V_LOAN_AMOUNT *
        (1 + (V_INTEREST_RATE / 100) * (V_TERM / 12));

    -- Calculate the amount already paid.
    SELECT NVL(SUM(Payment_Amount), 0)
    INTO V_PAID_AMOUNT
    FROM LOAN_PAYMENT
    WHERE Loan_ID = P_LOAN_ID
      AND Payment_Status = 'PAID';

    -- Calculate the outstanding balance.
    V_REMAINING_BALANCE :=
        GREATEST(V_TOTAL_DUE - V_PAID_AMOUNT, 0);

    IF V_REMAINING_BALANCE <= 0 THEN
        RAISE_APPLICATION_ERROR(
            -20022,
            'This loan has already been fully paid.'
        );
    END IF;

    -- Calculate the next installment.
    V_INSTALLMENT :=
        LEAST(
            ROUND(V_TOTAL_DUE / V_TERM, 2),
            V_REMAINING_BALANCE
        );

    -- Lock the customer's account and check its balance.
    SELECT Balance
    INTO V_ACCOUNT_BALANCE
    FROM ACCOUNT
    WHERE Account_ID = P_ACCOUNT_ID
    FOR UPDATE;

    IF V_ACCOUNT_BALANCE < V_INSTALLMENT THEN
        RAISE_APPLICATION_ERROR(
            -20023,
            'Insufficient account balance to pay the installment.'
        );
    END IF;

    -- Deduct the installment from the customer's account.
    UPDATE ACCOUNT
    SET Balance = Balance - V_INSTALLMENT
    WHERE Account_ID = P_ACCOUNT_ID;

    -- Record the new loan payment.
    INSERT INTO LOAN_PAYMENT (
        Loan_ID,
        Customer_ID,
        Account_ID,
        Payment_Date,
        Payment_Amount,
        Remaining_Balance,
        Payment_Status,
        Late_Fee,
        Account_Cut_Off_Date
    )
    VALUES (
        P_LOAN_ID,
        V_CUSTOMER_ID,
        P_ACCOUNT_ID,
        SYSDATE,
        V_INSTALLMENT,
        GREATEST(V_REMAINING_BALANCE - V_INSTALLMENT, 0),
        'PAID',
        0,
        TRUNC(SYSDATE)
    );

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        ROLLBACK TO SP_LOAN_PAYMENT;
        RAISE_APPLICATION_ERROR(
            -20024,
            'Approved loan or bank account not found.'
        );

    WHEN OTHERS THEN
        ROLLBACK TO SP_LOAN_PAYMENT;
        RAISE;
END;
/

-- Verify procedure compilation.
SELECT OBJECT_NAME, STATUS
FROM USER_OBJECTS
WHERE OBJECT_TYPE = 'PROCEDURE'
  AND OBJECT_NAME = 'P_RECORD_LOAN_PAYMENT';