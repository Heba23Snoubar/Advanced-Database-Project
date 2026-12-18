-- Task 1: Create HOMEWORKTS
-- Initial total size: 1000 MB
-- Three datafiles, autoextend by 10 MB.
-- Total maximum size: 2000 MB.
-- Run as SYSTEM.
-- Run as SYSTEM on Oracle Enterprise Edition (Windows).
SET SERVEROUTPUT ON;

DECLARE
    V_COUNT NUMBER;
BEGIN
    SELECT COUNT(*)
    INTO V_COUNT
    FROM DBA_TABLESPACES
    WHERE TABLESPACE_NAME = 'HOMEWORKTS';

    IF V_COUNT = 0 THEN
        EXECUTE IMMEDIATE q'[
            CREATE TABLESPACE HOMEWORKTS
            DATAFILE
                'C:\APP\SYSUSER\ORADATA\ORCL\HOMEWORK01.DBF'
                    SIZE 334M AUTOEXTEND ON NEXT 10M MAXSIZE 667M,
                'C:\APP\SYSUSER\ORADATA\ORCL\HOMEWORK02.DBF'
                    SIZE 333M AUTOEXTEND ON NEXT 10M MAXSIZE 667M,
                'C:\APP\SYSUSER\ORADATA\ORCL\HOMEWORK03.DBF'
                    SIZE 333M AUTOEXTEND ON NEXT 10M MAXSIZE 666M
        ]';

        DBMS_OUTPUT.PUT_LINE('HOMEWORKTS created successfully.');
    ELSE
        DBMS_OUTPUT.PUT_LINE('HOMEWORKTS already exists. No changes made.');
    END IF;
END;
/

-- Task 2: Tablespace expansion examples.
-- These commands have already been executed during practical testing.
-- Do not execute them again on the current database.

-- Increase an existing datafile:
-- ALTER DATABASE DATAFILE
-- '/u01/app/oracle/oradata/XE/homework01.dbf'
-- RESIZE 400M;



-- Task 3: Display tablespaces, sizes and physical paths.

SELECT
    TABLESPACE_NAME,
    FILE_NAME,
    ROUND(BYTES / 1024 / 1024, 2) AS FILE_SIZE_MB,
    ROUND(
        SUM(BYTES) OVER (PARTITION BY TABLESPACE_NAME)
        / 1024 / 1024, 2
    ) AS TOTAL_TABLESPACE_SIZE_MB
FROM DBA_DATA_FILES
ORDER BY TABLESPACE_NAME, FILE_NAME;

-- Display tablespace status and contents.

SELECT
    TABLESPACE_NAME,
    STATUS,
    CONTENTS
FROM DBA_TABLESPACES
ORDER BY TABLESPACE_NAME;
