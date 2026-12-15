-- Extra privileges needed to BUILD THE PROJECT inside HOMEWORKU.
-- Run as SYSTEM, after 03_profile_user_role.sql.
--
-- Task 5 gives HOMEWORKU only CREATE SESSION and CREATE TABLE (kept as is
-- in 03_profile_user_role.sql). The project, however, needs sequences
-- (Oracle 11g has no IDENTITY columns), triggers and stored procedures
-- inside the same schema, so these three privileges are granted here,
-- separately, to keep Task 5 literal.

GRANT CREATE SEQUENCE  TO HOMEWORKU;
GRANT CREATE TRIGGER   TO HOMEWORKU;
GRANT CREATE PROCEDURE TO HOMEWORKU;

SELECT GRANTEE, PRIVILEGE
FROM DBA_SYS_PRIVS
WHERE GRANTEE = 'HOMEWORKU'
ORDER BY PRIVILEGE;
