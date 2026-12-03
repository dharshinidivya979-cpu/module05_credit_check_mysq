# Advanced PL/SQL Capstone Project

Two modules from the 10-module roadmap, each in a single SQL file you can run end to end.

| File | Database | Module |
|---|---|---|
| `bulk_batch_engine.sql` | Oracle 12c+ (XE 21c is fine) | Bulk Collect & FORALL high-throughput batch engine |
| `bulk_batch_engine_mysql.sql` | MySQL 8 (MySQL Workbench) | Same idea, rewritten for MySQL (see note below) |
| `module05_compound_trigger.sql` | Oracle 11g+ | Compound trigger for mutating-table-safe credit validation |

> **Important:** PL/SQL is Oracle-only. `BULK COLLECT`, `FORALL`, `SAVE EXCEPTIONS`, `NOCOPY`
> and compound triggers do not exist in MySQL, and MySQL Workbench cannot connect to Oracle.
> Use the Oracle files for the real PL/SQL features. The MySQL file reproduces the chunking
> and error-logging ideas with stored procedures, but it is not PL/SQL.

---

## 1. Setup (Oracle files)

1. Install **Oracle Database XE** (free): oracle.com/database/technologies/xe-downloads
2. Install **Oracle SQL Developer** (free). It is the Oracle equivalent of MySQL Workbench.
3. In SQL Developer, click the green **+** to create a connection:
   - Username / password: your own user, or `system` with the password set at install
   - Hostname: `localhost`
   - Port: `1521`
   - Service name: `XEPDB1`
4. Click **Test**, then **Connect**.

No Oracle install? [Oracle Live SQL](https://livesql.oracle.com) runs PL/SQL in the browser,
but the 100,000-row seed may hit its limits.

## 2. Running the Oracle files

1. File > Open the `.sql` file.
2. Press **F5** (Run Script). Do **not** use Ctrl+Enter, which runs a single statement only.
3. Read the **Script Output** tab. Each file drops and recreates its own objects, so it is safe to re-run.

### Module: Bulk batch engine (`bulk_batch_engine.sql`)

What it builds:

- Tables `src_transactions`, `tgt_ledger`, `batch_run_log`, `batch_err_log`
- 100,000 seeded rows, including deliberate bad rows (NULL accounts, negative amounts)
- Package `batch_engine` with:
  - `BULK COLLECT ... LIMIT` (default chunk 5,000) so memory stays bounded
  - `IN OUT NOCOPY` collection passed by reference
  - `FORALL ... SAVE EXCEPTIONS`, with ORA-24381 caught and each failed row written to `batch_err_log`
  - One COMMIT per chunk

Expected result: 100,000 rows read, about 99,900 loaded into `tgt_ledger`, about 100 errors logged
(`ORA-02290` and `ORA-01400`). Typical run time is a few seconds.

Run again with a different chunk size:

```sql
UPDATE src_transactions SET status = 'NEW';
TRUNCATE TABLE tgt_ledger;
TRUNCATE TABLE batch_err_log;
EXEC batch_engine.run_batch(10000);
SELECT * FROM batch_run_log ORDER BY run_id DESC;
```

### Module 05: Compound trigger (`module05_compound_trigger.sql`)

What it builds:

- Tables `customers_tier`, `orders_hdr`, `orders_line`
- Trigger `trg_orders_line_credit_chk`:
  - **AFTER EACH ROW** only collects affected `order_id` keys (avoids ORA-04091)
  - **AFTER STATEMENT** recomputes order totals, checks the customer credit limit once, and
    updates `orders_hdr.total_amount` and `customers_tier.current_exposure`
  - Raises `ORA-20042` when the limit is exceeded, which rolls back the whole statement

Expected test results (also written as comments inside the file):

| Test | Action | Expected |
|---|---|---|
| T1 | One INSERT across two orders | order 100 = 3500, order 200 = 400 |
| T2 | Raise qty so customer 1 goes over limit | `ORA-20042`, no change |
| T3 | Cancel a line | order 100 = 2000 |
| T4 | One UPDATE across both orders | order 100 = 2200, order 200 = 500 |
| T5 | Push customer 2 past its 500 limit | `ORA-20042` |
| Final | Exposure | customer 1 = 2200, customer 2 = 500 |

## 3. Running the MySQL file (`bulk_batch_engine_mysql.sql`)

1. Open MySQL Workbench and connect to your local MySQL 8 server.
2. File > Open SQL Script, choose the file.
3. Press **Ctrl+Shift+Enter** (execute all).
4. It creates database `batch_engine_db`, seeds 100,000 rows, creates procedure `run_batch`,
   runs `CALL run_batch(5000);`, and shows the verification results in the result tabs.

How the Oracle features map to MySQL:

| Oracle | MySQL version |
|---|---|
| `BULK COLLECT ... LIMIT` | Chunks selected by `txn_id` range |
| `FORALL` | One bulk `INSERT ... SELECT` per chunk |
| `SAVE EXCEPTIONS` | Invalid rows filtered out and written to `batch_err_log` |
| `NOCOPY` | Not applicable (rows never leave the database) |

## 4. Troubleshooting

| Problem | Fix |
|---|---|
| Errors on the first line in MySQL Workbench | You are running an Oracle file. Use `bulk_batch_engine_mysql.sql`, or run the Oracle files in SQL Developer |
| `ORA-00942: table or view does not exist` | The tables were not created. Run the full file with F5, not a single statement |
| `PLS-00905` / `PLS-00201` | Compile error. Run `SHOW ERRORS PACKAGE BODY batch_engine` (or `SHOW ERRORS TRIGGER ...`) and read the line number |
| No `DBMS_OUTPUT` text | Run `SET SERVEROUTPUT ON` or open View > Dbms Output |
| `ORA-04091: table is mutating` | A row-level trigger queried its own table. In this project the query lives only in AFTER STATEMENT |
| `ORA-01031: insufficient privileges` | Connect as a user with CREATE TABLE, CREATE PROCEDURE and CREATE TRIGGER rights |
| MySQL Error 1175 (safe update mode) | The MySQL file already runs `SET SQL_SAFE_UPDATES = 0;`. Run the whole file from the top |

If something still fails, copy the exact error message (with the line number) and the tool you
used (SQL Developer or MySQL Workbench) when asking for help.
