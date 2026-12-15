-- Task 5 (prerequisite): create the HOMEWORKU user if it does not exist.
-- Run as SYSTEM, AFTER 02_tablespace.sql and BEFORE 03_profile_user_role.sql.
-- (03_profile_user_role.sql only ALTERs the user, it does not create it.)
-- Change the password below if you want a different one.

SET DEFINE OFF;
SET SERVEROUTPUT ON;

DECLARE
    V_COUNT NUMBER;
BEGIN
    SELECT COUNT(*) INTO V_COUNT
    FROM DBA_USERS
    WHERE USERNAME = 'HOMEWORKU';

    IF V_COUNT = 0 THEN
        EXECUTE IMMEDIATE
            'CREATE USER HOMEWORKU IDENTIFIED BY Homework123
             DEFAULT TABLESPACE HOMEWORKTS
             QUOTA 100M ON HOMEWORKTS';
        DBMS_OUTPUT.PUT_LINE('HOMEWORKU created.');
    ELSE
        DBMS_OUTPUT.PUT_LINE('HOMEWORKU already exists.');
    END IF;
END;
/
