-- Task 2: Prevent deletion of protected bank accounts.
-- An account cannot be deleted if:
-- 1. Its balance is greater than zero.
-- 2. It has an associated loan with an outstanding balance.
-- Run as HOMEWORKU.

CREATE OR REPLACE TRIGGER TRG_PROTECT_ACCOUNT_DELETE
BEFORE DELETE
ON ACCOUNT
FOR EACH ROW
DECLARE
    V_UNPAID_LOANS NUMBER;
BEGIN
    -- Prevent deletion when the account has a positive balance.
    IF :OLD.Balance > 0 THEN
        RAISE_APPLICATION_ERROR(
            -20003,
            'Account cannot be deleted because its balance is positive.'
        );
    END IF;

    -- Check whether the account is associated with an unpaid loan.
    SELECT COUNT(*)
    INTO V_UNPAID_LOANS
    FROM LOAN_PAYMENT LP
    JOIN LOAN L ON L.Loan_ID = LP.Loan_ID
    WHERE LP.Account_ID = :OLD.Account_ID
      AND L.Approval_Status = 'APPROVED'
      AND LP.Remaining_Balance > 0;

    IF V_UNPAID_LOANS > 0 THEN
        RAISE_APPLICATION_ERROR(
            -20004,
            'Account cannot be deleted because it has an unpaid loan.'
        );
    END IF;
END;
/

-- Verify trigger compilation.
SELECT TRIGGER_NAME, STATUS
FROM USER_TRIGGERS
WHERE TRIGGER_NAME = 'TRG_PROTECT_ACCOUNT_DELETE';