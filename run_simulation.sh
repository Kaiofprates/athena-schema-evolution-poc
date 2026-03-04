#!/bin/bash
set -e

# Change to the simulation directory
cd "$(dirname "$0")"

echo "1. Generating Parquet files..."
# This creates data/v1_double/part1.parquet and data/v2_decimal/part2.parquet
docker run --rm -v $(pwd):/app -w /app python:3.10-slim bash -c "pip install pandas pyarrow --quiet && python3 generate_data.py"

echo "2. Starting Trino and MinIO..."
docker compose up -d

echo "Waiting for Trino to be ready..."
until docker exec trino-athena trino --execute "SELECT 1" &> /dev/null; do
  echo -n "."
  sleep 5
done
echo " Ready!"

echo "3. Creating table as DOUBLE (Normal state)..."
docker exec trino-athena trino --execute "
CREATE SCHEMA IF NOT EXISTS hive.default;
CREATE TABLE IF NOT EXISTS hive.default.metrics (
    id BIGINT,
    value DOUBLE
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);
"

echo "4. Copying INITIAL files (DOUBLE) to minio..."
docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  s3 mb s3://metrics-bucket || true
docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  s3 sync /data/v1_double s3://metrics-bucket/data/

echo "5. Querying table (Initial state - All DOUBLE):"
docker exec trino-athena trino --execute "SELECT * FROM hive.default.metrics;"

echo "6. SIMULATING CHANGE TO DECIMAL (Metadata Change)..."
docker exec trino-athena trino --execute "DROP TABLE hive.default.metrics;"
docker exec trino-athena trino --execute "
CREATE TABLE hive.default.metrics (
    id BIGINT,
    value DECIMAL(10,2)
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);
"

echo "7. Adding new data as DECIMAL (File Change)..."
docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  s3 sync /data/v2_decimal s3://metrics-bucket/data/

echo "8. Querying table (Broken state - Mixture of Double files and Decimal files vs Decimal Metadata):"
# In Trino/Athena, this often fails or returns null for the incompatible files
docker exec trino-athena trino --execute "SELECT * FROM hive.default.metrics;" || echo "Failed as expected (schema mismatch)"

echo "9. SIMULATING ROLLBACK TO DOUBLE..."
docker exec trino-athena trino --execute "DROP TABLE hive.default.metrics;"
docker exec trino-athena trino --execute "
CREATE TABLE hive.default.metrics (
    id BIGINT,
    value DOUBLE
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);
"

echo "10. Querying table (After Rollback - INCONSISTENT):"
echo "Note: The files uploaded in step 7 (Decimal) will be incompatible with Double metadata."
docker exec trino-athena trino --execute "SELECT * FROM hive.default.metrics;"

echo "----------------------------------------------------"
echo "SOLUÇÃO: CTAS para padronizar o schema"
echo "----------------------------------------------------"
echo "Como o schema está inconsistente, criamos uma nova tabela forçando o cast."
echo "No Athena, poderíamos usar um Glue Crawler para tentar identificar, mas o cast manual é mais seguro."

docker exec trino-athena trino --execute "
CREATE TABLE hive.default.metrics_fixed WITH (format = 'PARQUET', external_location = 's3a://metrics-bucket/fixed-data/') AS
SELECT id, CAST(value AS DOUBLE) as value FROM hive.default.metrics;
"

echo "Resultado da tabela corrigida:"
docker exec trino-athena trino --execute "SELECT * FROM hive.default.metrics_fixed;"
