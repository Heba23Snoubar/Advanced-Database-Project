# ترتيب تشغيل السكربتات



| # | الملف | الحساب | ملاحظة |
|---|-------|--------|--------|
| 1 | `oracle/01_environment.sql` | SYSTEM | معلومات البيئة |
| 2 | `oracle/02_tablespace.sql` | SYSTEM | HOMEWORKTS |
| 3 | `oracle/03a_create_user.sql` | SYSTEM | ينشئ HOMEWORKU إن لم يكن موجوداً |
| 4 | `oracle/03_profile_user_role.sql` | SYSTEM | Profile والصلاحيات والدور |
| 5 | `oracle/06a_project_privileges.sql` | SYSTEM | Sequence وTrigger وProcedure للمستخدم |
| 6 | `oracle/06b_other_account.sql` (الجزء A) | SYSTEM | حساب آخر وجدول وصلاحيات الدور |
| 7 | `oracle/04_redo_logs.sql` | SYSTEM | Redo Log |
| 8 | `oracle/06_schema.sql` | **HOMEWORKU** | الجداول والبيانات التجريبية |
| 9 | `plsql/05_audit.sql` | **HOMEWORKU** | سجل التدقيق JSON واستعلام 1001 |
| 10 | `plsql/01..04` | HOMEWORKU | إجراءات هبة سنوبر |
| 11 | `oracle/07_verify.sql` | HOMEWORKU | قائمة التحقق |
| 12 | `oracle/06b_other_account.sql` (الجزء B) | HOMEWORKU | اختبار صلاحيات الدور |

بعد تغيير أي جدول بـ `06_schema.sql` يجب اعادة تشغيل `plsql/05_audit.sql` لأن إعادة بناء الجداول تحذف الـ triggers وسجل التدقيق.
