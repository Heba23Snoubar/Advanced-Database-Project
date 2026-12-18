# Data Warehouse & OLAP â€” Dimensional Design

**Project:** Advanced Database Project 2026â€“2027
**Owner:** Khadija â€” Data Warehouse & OLAP
**Implementation support:** Heba (review and execution support)
**Source schema:** `HOMEWORKU`
**Target environment:** Oracle Database 11g Enterprise Edition
**Document version:** 0.2 â€” Reviewed against the current source data
**Status:** Design baseline; listed pending decisions must be confirmed before final ETL/refresh implementation.

---

## 1. Purpose and scope

The Data Warehouse supports historical reporting and OLAP analysis for:

1. Bank transaction counts and amounts by time and branch geography.
2. Loan-payment amounts and late fees by time and branch geography.
3. The required 2026 hierarchy: `Region â†’ City â†’ Quarter`.
4. Branch ranking, cumulative transaction totals, previous-period comparison, and growth.
5. Reconciliation of warehouse facts against the operational `HOMEWORKU` schema.

The operational schema is the source of truth and must not be modified by warehouse ETL. The first implementation focuses on transaction and payment events. Loan-application prediction / Weka target definition remains coordinated with the teammate responsible for Weka/ARFF; a `LATE` payment is not, by itself, a definition of `Loan_Default`.

## 2. Source data and validation evidence

The current operational schema contains `BANK_TRANSACTION`, `LOAN_PAYMENT`, `LOAN`, `ACCOUNT`, `BRANCH`, `CUSTOMER`, `CUSTOMER_ACCOUNT`, and `EXTERNAL_CUSTOMER` among its relevant tables. The exact source names must be retained in ETL mapping and reconciliation queries.

### 2.1 Account ownership validation

| Validation | Observed result |
|---|---:|
| Accounts | 48 |
| Accounts mapped to at least one customer | 48 |
| Single-owner accounts | 40 |
| Shared accounts | 8 |
| Accounts whose ownership shares do not sum to 100% | 0 |
| Accounts without an owner | 0 |

All 253 payment rows also passed the account-owner relationship check. The shared-account mapping is represented by `CUSTOMER_ACCOUNT` and `OWNERSHIP_SHARE`.

### 2.2 Branch address validation

All 8 current branch addresses follow the tested format:

`Region, City, Street`

All 8 rows produced non-null Region, City, and Street components. The original address must still be retained in the warehouse dimension for traceability. ETL must log malformed future addresses rather than silently assigning an incorrect geography.

### 2.3 Transaction validation

The current `BANK_TRANSACTION` table contains 451 unique transaction IDs and no unexpected transaction types:

| Type | Rows currently observed |
|---|---:|
| `DEPOSIT` | 169 |
| `TRANSFER` | 123 |
| `WITHDRAWAL` | 159 |
| **Total** | **451** |

The 123 transfers comprise 79 internal transfers (`RECEIVER_ACCOUNT_ID` populated) and 44 external transfers (`ECUSTOMER_ID` populated). The seed-data generator specifies 450 generated transactions. The additional observed row is transaction 451, described as `Audit demo deposit`.

**ETL classification rule:** transaction 451 is a test-data candidate, not automatically accepted as a business event. Before the first warehouse load, confirm its provenance against the audit/test script. If confirmed as a test row, record its source table, source key, exclusion reason, and approval in an explicit ETL exclusion register. Do not use a broad filter such as `DESCRIPTION LIKE '%demo%'`, and do not delete or alter the operational row. Current descriptive statistics above include this candidate until its classification is approved.

The source `AMOUNT` is positive. The warehouse must retain the source amount and use `TRANSACTION_TYPE` to distinguish deposits, withdrawals, and transfers. Do not invent negative signs for withdrawals without an approved accounting rule.

### 2.4 Loan and payment validation

The current payment data contains 253 rows:

| Payment status | Count | Payment amount total | Late-fee total |
|---|---:|---:|---:|
| `PAID` | 224 | 251,399.34 | 0 |
| `LATE` | 29 | 47,246.90 | 2,362.31 |
| **Total** | **253** | **298,646.24** | **2,362.31** |

The date test confirmed:

- All 224 `PAID` rows have `PAYMENT_DATE` equal to `ACCOUNT_CUT_OFF_DATE` (date portion).
- All 29 `LATE` rows have `PAYMENT_DATE` after `ACCOUNT_CUT_OFF_DATE` by 3â€“25 days.
- All 29 late rows have a positive late fee.

The seed-data logic calculates `ACCOUNT_CUT_OFF_DATE` from the scheduled due date (`v_due`) and stores the actual payment date separately in `PAYMENT_DATE`. Therefore, in this dataset, `ACCOUNT_CUT_OFF_DATE` is treated analytically as **Due Date** and mapped to `DUE_DATE_KEY`. Preserve the original source-column name in ETL documentation because the source name is not self-explanatory.

Loan/payment relationship checks passed for all 253 rows:

- Payment customer matches the customer on the referenced loan: 253/253.
- Payment account is linked to that customer in `CUSTOMER_ACCOUNT`: 253/253.
- Payment account has a branch that can be derived: 253/253.
- Payment IDs are distinct: 253/253.

There are 25 loans in the current data: 19 `APPROVED` loans with all 253 payments, and 6 `REJECTED` loans with no payments. No `PENDING` loan is present in the current sample, although the source generator can produce that status.

## 3. Dimensional architecture

**Selected architecture: Fact Constellation (two related Star Schemas) with conformed dimensions.**

Transaction events and loan-payment events have different grains and different measures. They must remain in separate fact tables. Joining raw transaction rows directly to raw payment rows would create row multiplication and inflate totals.

```text
                         DIM_TIME
                    /       |        \
                   /        |         \
     FACT_BANK_TRANSACTION  |   FACT_LOAN_PAYMENT
          |       |         |       |       |
          |       |         |       |       +---- DIM_LOAN
          |       |         |       +------------ DIM_CUSTOMER
          |       |         +-------------------- DIM_BRANCH
          |       +------------------------------ DIM_ACCOUNT
          +-------------------------------------- DIM_EXTERNAL_CUSTOMER (optional)

     BRIDGE_ACCOUNT_CUSTOMER connects DIM_ACCOUNT and DIM_CUSTOMER
     for account-owner analysis; it is not joined naÃ¯vely into additive totals.
```

The branch, account, customer, and date dimensions are conformed where applicable. A flattened `DIM_BRANCH` is preferred over a normalized geography snowflake because the required reporting hierarchy is simple and the source provides a parseable branch address.

## 4. Fact tables and grain

### 4.1 `FACT_BANK_TRANSACTION`

**Grain:** exactly one warehouse row for each included source row in `BANK_TRANSACTION`.

Proposed foreign-key roles and lineage fields:

- `TRANSACTION_DATE_KEY` â†’ `DIM_TIME`.
- `SENDER_ACCOUNT_KEY` â†’ `DIM_ACCOUNT`.
- `RECEIVER_ACCOUNT_KEY` â†’ `DIM_ACCOUNT`, nullable for non-internal transfers.
- `SENDER_BRANCH_KEY` â†’ `DIM_BRANCH`; this is the default branch attribution for transaction totals and branch performance.
- `RECEIVER_BRANCH_KEY` â†’ `DIM_BRANCH`, nullable and used only for a separate internal-transfer destination analysis. Do not add sender and receiver branch totals together.
- `EXTERNAL_CUSTOMER_KEY`, nullable, for external transfers if the optional external-counterparty dimension is implemented.
- `SOURCE_TRANSACTION_ID` as a degenerate source identifier for reconciliation and traceability.
- `CARD_USED_FLAG`, derived from whether source `CARD_ID` is populated. No card number or CVV is copied.

Measures:

- `TRANSACTION_COUNT = 1` per row.
- `TRANSACTION_AMOUNT` copied from source `AMOUNT`, preserving its positive value.

`TRANSACTION_TYPE` is retained as a descriptive fact attribute or a small dimension attribute, according to the final DDL choice. Grouping by type must not alter the grain.

**Branch-attribution policy:** use the sender account's branch as the single default branch for each transaction. For internal transfers, the receiver branch can be retained as a second role for flow analysis, but it must not be included in the default branch total. For external transfers, the receiver-branch role is null.

### 4.2 `FACT_LOAN_PAYMENT`

**Grain:** exactly one warehouse row for each source row in `LOAN_PAYMENT`.

Proposed foreign-key roles and lineage fields:

- `PAYMENT_DATE_KEY` â†’ `DIM_TIME` using source `PAYMENT_DATE`.
- `DUE_DATE_KEY` â†’ `DIM_TIME` using source `ACCOUNT_CUT_OFF_DATE` (validated as due date in the current data-generation logic).
- `ACCOUNT_KEY` â†’ `DIM_ACCOUNT`.
- `CUSTOMER_KEY` â†’ `DIM_CUSTOMER`.
- `LOAN_KEY` â†’ `DIM_LOAN`.
- `BRANCH_KEY` â†’ `DIM_BRANCH`, derived through the payment account's `BRANCH_ID`.
- `SOURCE_PAYMENT_ID` as a degenerate source identifier for reconciliation.

Measures and attributes:

- `PAYMENT_COUNT = 1` per row.
- `PAYMENT_AMOUNT` copied from source.
- `LATE_FEE`; preserve source nullability in staging, and use `NVL(LATE_FEE, 0)` only in additive fee calculations.
- `REMAINING_BALANCE`, retained for point-in-time analysis.
- `PAYMENT_STATUS`.
- `DAYS_LATE`, derived as `TRUNC(PAYMENT_DATE) - TRUNC(ACCOUNT_CUT_OFF_DATE)`; it may be computed in ETL or in queries and must not be negative for rows classified `LATE`.

`REMAINING_BALANCE` is **semi-additive**: it can be examined at a selected point in time, but balances from successive payments must not be summed as ordinary payment amounts. Likewise, `LOAN_AMOUNT` is a loan-level attribute and must not be summed across the payment-grain fact after joining to every payment.

The rejected loans have no payment rows and therefore do not create artificial rows in `FACT_LOAN_PAYMENT`. If reporting later requires counts or amounts of loan applications by approval status, that is a separate requirement and may justify a separate `FACT_LOAN_APPLICATION`; it is not part of the initial payment fact.

## 5. Dimensions and bridge

### 5.1 `DIM_TIME`

A conformed calendar dimension used in multiple roles. Proposed attributes:

- `TIME_KEY` (date key, convention `YYYYMMDD`).
- `FULL_DATE`.
- `CALENDAR_YEAR`.
- `QUARTER_NUMBER` and `QUARTER_LABEL`.
- `MONTH_NUMBER` and `MONTH_NAME`.
- `DAY_OF_MONTH` and `DAY_OF_WEEK`.

Populate every calendar day in the minimum-to-maximum range required by transaction, payment, due, and (if used) loan-application dates. Reuse this dimension through role-specific foreign keys; do not create separate physical date dimensions for each role.

### 5.2 `DIM_BRANCH`

Proposed attributes:

- `BRANCH_KEY` â€” warehouse surrogate key.
- `SOURCE_BRANCH_ID` â€” operational natural key.
- `BRANCH_CODE`.
- `SOURCE_ADDRESS` â€” original source value.
- `REGION`, `CITY`, `STREET` â€” parsed from `SOURCE_ADDRESS` using the validated `Region, City, Street` convention.

The ETL must flag addresses that do not contain exactly the expected components. The original address is retained so parsing can be corrected without losing provenance.

### 5.3 `DIM_ACCOUNT`

Proposed attributes:

- `ACCOUNT_KEY` â€” warehouse surrogate key.
- `SOURCE_ACCOUNT_ID` â€” operational natural key.
- `ACCOUNT_TYPE`.
- `OPENING_DATE_KEY` â†’ `DIM_TIME` if the account-opening date is required for analysis.

Do not treat the source `BALANCE` as a static descriptive attribute: it is a changing balance and must not be summed as though it were an event measure. If account-balance history is required, design a separate periodic snapshot fact.

### 5.4 `DIM_CUSTOMER`

Proposed attributes:

- `CUSTOMER_KEY` â€” warehouse surrogate key.
- `SOURCE_CUSTOMER_ID` â€” operational natural key.
- `DATE_OF_BIRTH` or an appropriately derived age group only where required and approved.

Avoid copying names, phone numbers, email, or full address unless the analytical requirement explicitly needs them. Historical age grouping must be calculated relative to the event/reporting date, not simply the customer's current age.

### 5.5 `DIM_LOAN`

Proposed attributes:

- `LOAN_KEY` â€” warehouse surrogate key.
- `SOURCE_LOAN_ID` â€” operational natural key.
- `LOAN_AMOUNT`.
- `INTEREST_RATE`.
- `TERM`.
- `APPROVAL_STATUS`.
- `APPLICATION_DATE_KEY` â†’ `DIM_TIME`.

Loan-level attributes must not be summed at payment grain. Rejected loans may exist in the dimension even though they have no matching payment fact rows.

### 5.6 Optional external-counterparty representation

`EXTERNAL_CUSTOMER` may be represented by a small `DIM_EXTERNAL_CUSTOMER` if external-counterparty analysis is required. Otherwise, retain the source external-customer identifier as a traceable degenerate identifier in the transaction fact. Do not copy IBAN or external account numbers unless explicitly required and approved.

### 5.7 `BRIDGE_ACCOUNT_CUSTOMER`

The operational `CUSTOMER_ACCOUNT` is an M:N relationship. The warehouse bridge will contain:

- `ACCOUNT_KEY`.
- `CUSTOMER_KEY`.
- `OWNERSHIP_SHARE`.

Current data validation confirms 48 mapped accounts, 40 single-owner accounts, 8 shared accounts, no unowned accounts, and ownership shares summing to 100% for every account.

Do not put a single `CUSTOMER_KEY` in `FACT_BANK_TRANSACTION` as though every account had exactly one owner. For customer-attributed transaction analysis, allocate the transaction amount by `OWNERSHIP_SHARE` only in a clearly identified allocated measure/query. Such allocated customer totals must not be added back to unallocated bank totals. The current source relationship has no validated historical ownership periods, so the initial bridge represents the current/source relationship only.

For `FACT_LOAN_PAYMENT`, the source row already identifies one `CUSTOMER_ID` and one `ACCOUNT_ID`; all 253 current payment rows passed both the loan-customer and account-owner checks. These direct keys can therefore be used without expanding the payment fact through the bridge.

## 6. Surrogate keys, source keys, and history

Each physical dimension uses a warehouse-generated surrogate primary key. The corresponding source ID is retained as a natural key for matching, lineage, and reconciliation. Fact tables reference surrogate keys, not operational IDs, except for degenerate lineage identifiers.

The first implementation uses a controlled current-state / Type 1 loading approach unless reliable source history is supplied. Do not claim Type 2 historical tracking for branch, account, or ownership changes when the operational schema does not provide effective-dated history.

## 7. ETL and data-quality rules

1. Read from `HOMEWORKU`; do not update operational source rows.
2. Stage source rows and preserve source primary keys for reconciliation.
3. Classify known test/demo records through an explicit exclusion register with a reason; do not delete source data or apply broad description-based exclusions.
4. Load dimensions before facts and resolve all surrogate keys through source natural keys.
5. Parse branch addresses and route invalid rows to an exception report.
6. Load one fact row per approved source event at the declared grain.
7. Keep transaction amounts positive; distinguish financial event types by `TRANSACTION_TYPE`.
8. Keep payments and transactions in separate facts. Aggregate each fact independently before combining results at a common reporting grain.
9. Make loads repeatable using source keys and controlled `MERGE`/upsert or documented full-reload logic. Do not create an unsafe script that duplicates fact rows on rerun.
10. Reconcile row counts and additive measures back to the source, documenting any approved test exclusions.

## 8. Partitioning strategy

Quarterly range partitioning is proposed for `FACT_BANK_TRANSACTION` using `TRANSACTION_DATE_KEY`. The observed transaction range spans 2025 Q4 through 2026 Q4. Future partitions or a controlled `MAXVALUE` partition must be considered so later loads do not fail.

Partitioning is an implementation/environment gate, not an assumed capability. Before execution, verify Oracle's partitioning option, the target schema's privileges, and the applicable license/usage authorization. The earlier Oracle XE environment check must not be used as evidence about this current Enterprise Edition instance. If partitioning is unavailable or not authorized, document the limitation and provide a non-partitioned fallback rather than claiming partitioning succeeded.

The current sample is small (hundreds of events); partitioning is primarily a required architectural/academic demonstration here, not a claim of measurable performance improvement on this sample.

## 9. Materialized views and Fast Refresh

The required reporting grain is at least `REGION Ã— YEAR Ã— QUARTER`, with the city level also available for the detailed 2026 report.

Because the two fact tables have different grains, do not join their raw rows before aggregation. The preferred safe design is:

1. Aggregate transaction count and amount from `FACT_BANK_TRANSACTION` by the required time/geography grain.
2. Aggregate payment amount and late fees from `FACT_LOAN_PAYMENT` independently at the same grain.
3. Combine the two aggregate result sets at the common grain for reporting.

A candidate implementation is one aggregate materialized view per fact plus a regular reporting view that joins the aggregates. This avoids fact-to-fact fan-out. Whether a single combined materialized view can meet Oracle 11g Fast Refresh restrictions is not assumed; inspect the exact query with `DBMS_MVIEW.EXPLAIN_MVIEW`, create the required materialized view logs only after privilege/operational approval, and run an actual FAST refresh test. Record the observed refresh capability and any fallback (COMPLETE refresh) in the implementation report.

## 10. Required OLAP queries

### Query 1 â€” 2026 hierarchical summary

Report 2026 results by:

`REGION â†’ CITY â†’ QUARTER`

Include transaction count, transaction amount, payment amount, and late fees. Use `ROLLUP` or `GROUPING SETS` for detail and subtotal levels. Aggregate transaction and payment facts separately before combining them; preserve groups that appear in only one fact source.

### Query 2 â€” branch performance

For 2026, report branch-level transaction totals using the approved sender-branch attribution. Include:

- Branch rank (for example, `RANK`).
- Cumulative transaction amount (`SUM ... OVER`).
- Previous-quarter amount (`LAG`).
- Period-over-period growth, with division-by-zero handled using `NULLIF`.

A missing previous quarter should produce an undefined/null growth comparison, not a fabricated zero-growth result. Receiver branch may be used in a separate transfer-flow analysis, not in the default sender-branch totals.

## 11. Privacy and security

Do not copy `CARD_NUMBER`, `CVV_CODE`, IBAN, or external account numbers into the warehouse unless a specific requirement and approval justify it. Use only the keys and descriptive attributes needed for analytics. Avoid unnecessary customer personally identifiable information.

## 12. Decisions and status

| Decision | Current state |
|---|---|
| Architecture | Fact Constellation with two separate Star-style facts â€” accepted for design |
| Transaction grain | One row per source transaction â€” validated |
| Payment grain | One row per source loan payment â€” validated |
| Default transaction branch | Sender account branch â€” approved provisionally |
| Payment branch | Branch of the payment account â€” all 253 rows derivable |
| Branch address parsing | `Region, City, Street` â€” 8/8 validated |
| Shared account handling | Bridge with ownership share â€” 48/48 accounts validated |
| Customer allocation for transaction analysis | Weighted by ownership share only in explicitly allocated analysis â€” proposed |
| `ACCOUNT_CUT_OFF_DATE` meaning | Due date in current seed-data logic â€” validated against all current payment rows |
| Audit/demo transaction 451 | Test candidate; provenance/exclusion approval still required |
| SCD policy | Type 1/current-state initially; source history unavailable |
| Partitioning | Quarterly range proposed; current EE option/license/privileges must be checked |
| Fast Refresh | Must be tested against exact MV definitions on Oracle 11g |
| Loan default definition | Not defined by `LATE`; coordinate with Weka owner/team |
| Loan-application fact | Out of initial scope unless approval-status analysis is explicitly required |

## 13. Implementation sequence and handoff to Heba

1. Review and approve this design and the pending source/test-data classification.
2. Verify the target schema, Oracle partitioning capability, required privileges, and materialized-view-log policy.
3. Implement `02_fact_dimensions.sql`: create dimensions, bridge, facts, ETL staging/exclusion handling, and reconciliation tests.
4. Implement `03_partitioning.sql`: add/manage quarterly partitions and verify partition metadata/pruning where applicable.
5. Implement `04_materialized_view.sql`: analyze Fast Refresh capability, create logs/MVs, and test FAST refresh or document the permitted fallback.
6. Implement `05_analytical_queries.sql`: execute and validate the 2026 hierarchy and branch-performance analytics.
7. Preserve SQL execution logs and source-vs-warehouse reconciliation results for the final report.

Each implementation file must begin with its owner, execution account (`HOMEWORKU` unless approved otherwise), dependencies, execution order, rerun safety, and validation queries. Heba's implementation support should use this document as the contract: any change to source names, grain, attribution, or measures must be recorded and agreed before changing SQL.

---

**Document note:** This is the reviewed design baseline, not evidence that warehouse tables, partitions, materialized views, or ETL have already been created. Implementation success must be recorded separately with execution logs and reconciliation results.
