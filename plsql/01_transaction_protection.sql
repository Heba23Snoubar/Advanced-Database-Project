-- Task 1: Protect financial transactions.
-- Prevent UPDATE and DELETE on BANK_TRANSACTION.
-- Run as HOMEWORKU.

CREATE OR REPLACE TRIGGER TRG_PROTECT_BANK_TRANSACTION
BEFORE UPDATE OR DELETE
ON BANK_TRANSACTION
FOR EACH ROW
BEGIN
    IF UPDATING THEN
        RAISE_APPLICATION_ERROR(
            -20001,
            'Financial transactions cannot be updated.'
        );
    ELSIF DELETING THEN
        RAISE_APPLICATION_ERROR(
            -20002,
            'Financial transactions cannot be deleted.'
        );
    END IF;
END;
/

-- Verify trigger compilation.
SELECT TRIGGER_NAME, STATUS
FROM USER_TRIGGERS
WHERE TRIGGER_NAME = 'TRG_PROTECT_BANK_TRANSACTION';