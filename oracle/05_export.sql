-- Task 8: Data Pump Export
-- Export HOMEWORKU schema metadata only.
-- Run the SQL preparation as SYSTEM.

-- Check the existing Data Pump directory.

SELECT
    DIRECTORY_NAME,
    DIRECTORY_PATH
FROM DBA_DIRECTORIES
WHERE DIRECTORY_NAME = 'DATA_PUMP_DIR';

-- Grant directory access if DATA_PUMP_DIR exists.

DECLARE
    V_COUNT NUMBER;
BEGIN
    SELECT COUNT(*)
    INTO V_COUNT
    FROM DBA_DIRECTORIES
    WHERE DIRECTORY_NAME = 'DATA_PUMP_DIR';

    IF V_COUNT > 0 THEN
        EXECUTE IMMEDIATE
            'GRANT READ, WRITE ON DIRECTORY DATA_PUMP_DIR TO HOMEWORKU';
        DBMS_OUTPUT.PUT_LINE('Directory privileges granted.');
    ELSE
        DBMS_OUTPUT.PUT_LINE(
            'DATA_PUMP_DIR does not exist. Create a directory first.'
        );
    END IF;
END;
/

-- Run Data Pump from the Docker container shell, NOT from SQL Worksheet.
--
-- docker exec -it oracle11g bash
--
-- Then execute:
--
-- expdp HOMEWORKU@XE SCHEMAS=HOMEWORKU CONTENT=METADATA_ONLY DIRECTORY=DATA_PUMP_DIR DUMPFILE=homeworku_metadata.dmp LOGFILE=homeworku_export.log
--
-- Enter the HOMEWORKU password when prompted.
--
-- CONTENT=METADATA_ONLY exports database object definitions
-- without exporting table data.
