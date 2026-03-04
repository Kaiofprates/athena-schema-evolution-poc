# Athena/Glue Parquet Schema Evolution Inconsistency POC

This repository contains a Proof of Concept (POC) demonstrating a common data inconsistency issue that occurs in Amazon Athena and AWS Glue when the schema of a Parquet-backed table is changed from `DOUBLE` to `DECIMAL`, and then rolled back.

## The Problem
Parquet files embed their own schema, while the Glue Data Catalog (or Hive Metastore) maintains the table-level schema. When the table schema is altered (e.g., from `DOUBLE` to `DECIMAL(10,2)`), older Parquet files containing `DOUBLE` data become unreadable or return `NULL` values when queried through Athena. If new data is added during the "Broken" phase (as `DECIMAL`), a subsequent rollback of the table schema to `DOUBLE` leaves the new files unreadable.

## Simulating the Scenario Locally

This POC uses Docker, MinIO (as an S3 mock), and Trino (the engine behind Athena) to recreate the scenario locally.

### Prerequisites
- Docker and Docker Compose
- Python 3.10+ (used within a container for data generation)

### How to Run

Execute the `run_simulation.sh` script. This script automates the entire process:

```bash
./run_simulation.sh
```

### What the script does:
1. **Generates Parquet Files:** Uses `pyarrow` and `pandas` to generate two sets of Parquet files: one with `DOUBLE` values (v1) and another with `DECIMAL` values (v2).
2. **Starts Infrastructure:** Boots up MinIO and Trino using Docker Compose.
3. **Creates the Initial State:** Sets up a Trino table defined as `DOUBLE` and uploads the v1 Parquet files. A successful query is executed.
4. **Simulates the Breaking Change:** Alters the table schema to `DECIMAL` (representing an accidental or ill-advised migration) and uploads the v2 Parquet files.
5. **Queries the Broken State:** Demonstrates that a query fails or returns partial/null data due to a schema mismatch between the `DOUBLE` files and the `DECIMAL` table metadata.
6. **Performs a Rollback:** Reverts the table schema back to `DOUBLE`.
7. **Queries the Inconsistent State:** Shows that the table is still inconsistent because the v2 `DECIMAL` files are now incompatible with the `DOUBLE` metadata.
8. **Demonstrates the Solution:** Uses a `CREATE TABLE AS SELECT` (CTAS) operation to perform a cast and unify the data types in a new, healthy table.

## Solutions

If you encounter this in production, here are common ways to fix it:

1.  **CTAS (Create Table As Select) with CAST [Demonstrated]:** Create a new table and force a cast to the desired type.
    ```sql
    CREATE TABLE new_table AS
    SELECT id, CAST(value AS DOUBLE) as value FROM broken_table;
    ```
2.  **View with TRY_CAST:** If you cannot rewrite the data immediately, create a view that uses `TRY_CAST` to handle mismatches gracefully (returning `NULL` instead of breaking the query).
3.  **Reprocess with Spark (Glue Job):** Use a Glue ETL job with `mergeSchema` enabled to read the mixed Parquet files and rewrite them consistently.

## Note on Prevention
To avoid this issue, consider using modern table formats like **Apache Iceberg**, which handle schema evolution much more gracefully than plain Parquet with a Hive Metastore.
