-- Task 7: Redo Log Files
-- Run as SYSTEM.

-- Display current redo log groups and their status.

SELECT
    GROUP#,
    THREAD#,
    SEQUENCE#,
    MEMBERS,
    ROUND(BYTES / 1024 / 1024, 2) AS SIZE_MB,
    ARCHIVED,
    STATUS
FROM V$LOG
ORDER BY GROUP#;

-- Display physical redo log file paths.

SELECT
    GROUP#,
    MEMBER,
    TYPE,
    STATUS
FROM V$LOGFILE
ORDER BY GROUP#;

-- Force Oracle to switch to the next redo log file.

ALTER SYSTEM SWITCH LOGFILE;

-- Display the status again after switching.

SELECT
    GROUP#,
    THREAD#,
    SEQUENCE#,
    MEMBERS,
    ROUND(BYTES / 1024 / 1024, 2) AS SIZE_MB,
    ARCHIVED,
    STATUS
FROM V$LOG
ORDER BY GROUP#;
