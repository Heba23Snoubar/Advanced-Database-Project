# قاموس البيانات – نظام إدارة البنك (System Management Bank)

> إعداد: هبة عباس — مبني على المخطط العلائقي (ERD) في ملف الوظيفة.
> أنواع البيانات مقترحة لـ Oracle ويمكن تعديلها عند كتابة `06_schema.sql`.

## 1. نظرة عامة على الجداول

| # | الجدول | الوصف | النوع |
|---|--------|-------|-------|
| 1 | `BRANCH` | فروع البنك | رئيسي |
| 2 | `EMPLOYEE` | موظفو الفروع | تابع لـ Branch |
| 3 | `CUSTOMER` | عملاء البنك | رئيسي |
| 4 | `ACCOUNT` | الحسابات البنكية | تابع لـ Branch |
| 5 | `CUSTOMER_ACCOUNT` | ربط العملاء بالحسابات (M:N) | جدول ربط |
| 6 | `CARD` | البطاقات المصرفية | تابع لـ Account و Customer |
| 7 | `EXTERNAL_CUSTOMER` | عملاء خارج البنك (طرف في التحويلات) | رئيسي |
| 8 | `TRANSACTION` | المعاملات المالية | تابع لـ Account |
| 9 | `LOAN` | القروض | تابع لـ Customer |
| 10 | `LOAN_PAYMENT` | دفعات القروض | تابع لـ Loan |

> ملاحظة: `TRANSACTION` كلمة محجوزة في Oracle، لذلك نسمّي الجدول `BANK_TRANSACTION` في التنفيذ (أو نضعه بين علامتي اقتباس، والأفضل تجنّب ذلك).

## 2. تفاصيل الجداول

### 2.1 BRANCH — الفروع
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Branch_ID | NUMBER(10) | PK | لا | معرّف الفرع |
| Branch_Code | VARCHAR2(20) | UNIQUE | لا | رمز الفرع |
| Address | VARCHAR2(200) | | لا | عنوان الفرع بالصيغة `المنطقة، المدينة، الشارع` (تُستخرج منه المنطقة والمدينة عند تحميل المستودع) |
| Phone | VARCHAR2(20) | | نعم | هاتف الفرع |

### 2.2 EMPLOYEE — الموظفون
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Employee_ID | NUMBER(10) | PK | لا | معرّف الموظف |
| First_Name | VARCHAR2(50) | | لا | الاسم الأول |
| Last_Name | VARCHAR2(50) | | لا | الاسم الأخير |
| Position | VARCHAR2(50) | | نعم | المسمى الوظيفي |
| Branch_ID | NUMBER(10) | FK → Branch | لا | الفرع الذي يعمل فيه |

### 2.3 CUSTOMER — العملاء
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Customer_ID | NUMBER(10) | PK | لا | معرّف العميل |
| First_Name | VARCHAR2(50) | | لا | الاسم الأول |
| Last_Name | VARCHAR2(50) | | لا | الاسم الأخير |
| Date_of_Birth | DATE | | لا | تاريخ الميلاد (يُستخدم لاشتقاق الفئة العمرية) |
| Address | VARCHAR2(200) | | نعم | العنوان |
| Phone | VARCHAR2(20) | | نعم | الهاتف |
| Email | VARCHAR2(100) | UNIQUE | نعم | البريد الإلكتروني |

### 2.4 ACCOUNT — الحسابات
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Account_ID | NUMBER(10) | PK | لا | معرّف الحساب |
| Account_Number | VARCHAR2(30) | UNIQUE | لا | رقم الحساب |
| Account_Type | VARCHAR2(20) | | لا | نوع الحساب (SAVINGS / CURRENT / BUSINESS) |
| Balance | NUMBER(15,2) | CHECK ≥ 0 | لا | الرصيد الحالي |
| Opening_Date | DATE | | لا | تاريخ فتح الحساب |
| Branch_ID | NUMBER(10) | FK → Branch | لا | الفرع المالك للحساب |

### 2.5 CUSTOMER_ACCOUNT — ربط العملاء بالحسابات
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Customer_ID | NUMBER(10) | PK, FK → Customer | لا | العميل |
| Account_ID | NUMBER(10) | PK, FK → Account | لا | الحساب |
| Ownership_Share | NUMBER(5,2) | CHECK (0,100] | لا | نسبة الملكية % (الحساب المشترك) |

### 2.6 CARD — البطاقات
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Card_ID | NUMBER(10) | PK | لا | معرّف البطاقة |
| Card_Number | VARCHAR2(19) | UNIQUE | لا | رقم البطاقة |
| Card_Type | VARCHAR2(20) | | لا | DEBIT / CREDIT |
| Expiration_Date | DATE | | لا | تاريخ الانتهاء |
| CVV_Code | VARCHAR2(4) | | لا | رمز التحقق |
| Issue_Date | DATE | | لا | تاريخ الإصدار |
| Card_Status | VARCHAR2(20) | | لا | ACTIVE / BLOCKED / EXPIRED |
| Account_ID | NUMBER(10) | FK → Account | لا | الحساب المرتبط |
| Customer_ID | NUMBER(10) | FK → Customer | لا | صاحب البطاقة |

### 2.7 EXTERNAL_CUSTOMER — العملاء الخارجيون
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| ECustomer_ID | NUMBER(10) | PK | لا | معرّف العميل الخارجي |
| First_Name | VARCHAR2(50) | | لا | الاسم الأول |
| Last_Name | VARCHAR2(50) | | لا | الاسم الأخير |
| Bank_Name | VARCHAR2(100) | | لا | اسم البنك الآخر |
| IBAN_Number | VARCHAR2(34) | UNIQUE | نعم | رقم الآيبان |
| Account_Number | VARCHAR2(30) | | نعم | رقم حسابه في البنك الآخر |

### 2.8 BANK_TRANSACTION — المعاملات المالية
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Transaction_ID | NUMBER(10) | PK | لا | معرّف المعاملة |
| Transaction_Date | TIMESTAMP | | لا | تاريخ ووقت المعاملة |
| Transaction_Type | VARCHAR2(20) | CHECK | لا | `WITHDRAWAL` / `TRANSFER` / `DEPOSIT` |
| Amount | NUMBER(15,2) | CHECK > 0 | لا | المبلغ |
| Description | VARCHAR2(200) | | نعم | وصف المعاملة |
| Sender_Account_ID | NUMBER(10) | FK → Account | لا | حساب المرسل (حساب الشخص نفسه في السحب والإيداع) |
| Receiver_Account_ID | NUMBER(10) | FK → Account | نعم | حساب المستقبِل (يُستخدم في التحويل الداخلي) |
| ECustomer_ID | NUMBER(10) | FK → External_Customer | نعم | العميل الخارجي إن وُجد |
| Card_ID | NUMBER(10) | FK → Card | نعم | البطاقة المستخدمة (قد تكون بدون بطاقة) |
| Employee_ID | NUMBER(10) | FK → Employee | نعم | الموظف المنفّذ (يكون فارغاً عند الصراف الآلي) |

### 2.9 LOAN — القروض
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Loan_ID | NUMBER(10) | PK | لا | معرّف القرض |
| Loan_Amount | NUMBER(15,2) | CHECK > 0 | لا | مبلغ القرض |
| Interest_Rate | NUMBER(5,2) | | لا | نسبة الفائدة % |
| Term | NUMBER(4) | | لا | مدة القرض بالأشهر |
| Application_Date | DATE | | لا | تاريخ تقديم الطلب |
| Approval_Status | VARCHAR2(20) | | لا | PENDING / APPROVED / REJECTED |
| Customer_ID | NUMBER(10) | FK → Customer | لا | صاحب القرض |

### 2.10 LOAN_PAYMENT — دفعات القروض
| العمود | النوع | المفتاح | Null | الوصف |
|--------|-------|---------|------|-------|
| Payment_ID | NUMBER(10) | PK | لا | معرّف الدفعة |
| Loan_ID | NUMBER(10) | FK → Loan | لا | القرض المسدَّد |
| Customer_ID | NUMBER(10) | FK → Customer | لا | العميل الدافع |
| Account_ID | NUMBER(10) | FK → Account | لا | الحساب الذي يُخصم منه القسط |
| Payment_Date | DATE | | لا | تاريخ الدفعة |
| Payment_Amount | NUMBER(15,2) | CHECK > 0 | لا | مبلغ القسط |
| Remaining_Balance | NUMBER(15,2) | CHECK ≥ 0 | لا | المتبقي من القرض بعد الدفعة |
| Payment_Status | VARCHAR2(20) | | لا | PAID / LATE / PENDING |
| Late_Fee | NUMBER(15,2) | | نعم | غرامة التأخير |
| Account_Cut_Off_Date | DATE | | نعم | تاريخ الاستحقاق/الخصم من الحساب |

## 3. العلاقات

| الجدول الأب | الجدول الابن | النوع | القاعدة |
|-------------|--------------|-------|---------|
| Branch | Account | 1 : N | كل حساب يتبع فرعاً واحداً، وقد يخلو الفرع من حسابات |
| Branch | Employee | 1 : N | لكل موظف فرع واحد |
| Customer | Account | M : N (عبر Customer_Account) | الحساب لعميل واحد على الأقل، وقد يوجد عميل بلا حساب |
| Customer | Card | 1 : N | كل بطاقة لعميل واحد |
| Account | Card | 1 : N | كل بطاقة مرتبطة بحساب |
| Account | Transaction | 1 : N | المرسل إجباري، المستقبِل اختياري |
| Card | Transaction | 1 : N (اختياري) | معاملة بدون بطاقة ممكنة |
| Employee | Transaction | 1 : N (اختياري) | معاملة بدون موظف (ATM) ممكنة |
| External_Customer | Transaction | 1 : N (اختياري) | معاملة بدون عميل خارجي ممكنة |
| Customer | Loan | 1 : N | القرض لعميل واحد، وقد لا يملك العميل قروضاً |
| Loan | Loan_Payment | 1 : N | لا دفعة بدون قرض |
| Customer / Account | Loan_Payment | 1 : N | كل دفعة تخص عميلاً ويُسدَّد من حساب |

## 4. قرارات التصميم

تلتزم البنية بالمخطط العلائقي (ERD) المرفق بالوظيفة حرفياً: لا أعمدة ولا جداول مضافة. ما يلي هو كيف عالجنا النواقص دون تعديل المخطط.

| # | المشكلة | القرار |
|---|---------|--------|
| 1 | المطلوب 8 يحتاج «مستوى دخل العميل» وليس في Customer عمود دخل | يُشتق الدخل عند التصدير من سلوك العميل: **متوسط الإيداعات الشهرية** في حساباته (مجموع معاملات `DEPOSIT` على حساباته ÷ عدد الأشهر)، ثم يُصنَّف إلى LOW / MEDIUM / HIGH. يُنفَّذ في استعلام تصدير ARFF (عامر) |
| 2 | المطلوبان 5 و 6 يحتاجان المنطقة والمدينة وBranch فيه Address فقط | يُخزَّن العنوان بصيغة ثابتة `المنطقة، المدينة، الشارع` وتُستخرج المنطقة والمدينة بـ `REGEXP_SUBSTR` عند تحميل بُعد الفرع في المستودع (خديجة) |
| 3 | `TRANSACTION` كلمة محجوزة في Oracle | اسم الجدول `BANK_TRANSACTION` |
| 4 | `Sender_Account_ID` إجباري في المعاملات | اتفاقية المعاملات (أدناه) |
| 5 | الإصدار 11g لا يدعم `GENERATED AS IDENTITY` | المفاتيح الأساسية بـ Sequence وTrigger |

### اتفاقية المعاملات (Transaction_Type)

| النوع | Sender_Account_ID | Receiver_Account_ID | ECustomer_ID |
|-------|-------------------|---------------------|--------------|
| `DEPOSIT` | الحساب المودَع فيه | NULL | NULL |
| `WITHDRAWAL` | الحساب المسحوب منه | NULL | NULL |
| `TRANSFER` داخلي | حساب المرسل | حساب المستقبِل (يختلف عن المرسل) | NULL |
| `TRANSFER` خارجي | حساب المرسل | NULL | العميل الخارجي المستقبِل |

الإيداع والسحب يمكن أن يتما عبر بطاقة (ATM) فيكون `Employee_ID = NULL`، أو عبر موظف فيكون `Card_ID = NULL`.
