#!/bin/bash
set -e

# Change to the simulation directory
cd "$(dirname "$0")"

echo "1. Generating Parquet files..."
sudo docker run --rm -v $(pwd):/app -w /app python:3.10-slim bash -c "pip install pandas pyarrow --quiet && python3 generate_data.py"

echo "2. Restarting Infrastructure (Clean State)..."
sudo docker compose down
sudo rm -rf trino-data/*
sudo docker compose up -d

echo "Waiting for Trino to be ready..."
until sudo docker exec trino-athena trino --execute "SELECT 1" &> /dev/null; do
  echo -n "."
  sleep 5
done
echo " Ready!"

# Helper to run trino commands quietly
run_trino() {
    sudo docker exec trino-athena trino --execute "$1"
}

echo "3. Cleaning S3 and uploading INITIAL files (DOUBLE)..."
sudo docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  s3 rm s3://metrics-bucket --recursive || true

sudo docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  s3 mb s3://metrics-bucket || true

sudo docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  s3 sync /data/v1_double s3://metrics-bucket/data/

echo "4. Creating table as DOUBLE (Normal state)..."
run_trino "CREATE SCHEMA IF NOT EXISTS hive.default;
DROP TABLE IF EXISTS hive.default.metrics;
CREATE TABLE hive.default.metrics (
    id BIGINT,
    value DOUBLE
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);"

echo "5. Querying table (Initial state - All DOUBLE):"
run_trino "SELECT * FROM hive.default.metrics;"

echo "6. SIMULATING CHANGE TO DECIMAL (Metadata Change)..."
run_trino "DROP TABLE hive.default.metrics;"
run_trino "CREATE TABLE hive.default.metrics (
    id BIGINT,
    value DECIMAL(10,2)
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);"

echo "7. Adding new data as DECIMAL (File Change)..."
sudo docker run --rm -v $(pwd)/data:/data --network athena_simulation_default \
  --env AWS_ACCESS_KEY_ID=admin --env AWS_SECRET_ACCESS_KEY=password \
  amazon/aws-cli --endpoint-url http://minio-athena:9000 \
  s3 sync /data/v2_decimal s3://metrics-bucket/data/

echo "8. Querying table (Broken state - Mixture of Double files and Decimal files vs Decimal Metadata):"
run_trino "SELECT * FROM hive.default.metrics;" || echo ">> Failed as expected (schema mismatch in file scanning)"

echo "9. SIMULATING ROLLBACK TO DOUBLE..."
run_trino "DROP TABLE hive.default.metrics;"
run_trino "CREATE TABLE hive.default.metrics (
    id BIGINT,
    value DOUBLE
) WITH (
    format = 'PARQUET',
    external_location = 's3a://metrics-bucket/data/'
);"

echo "10. Querying table (After Rollback - Still Inconsistent):"
run_trino "SELECT * FROM hive.default.metrics;" || echo ">> Failed as expected (mixed Parquet formats vs DOUBLE metadata)"

echo "----------------------------------------------------"
echo "SOLUÇÃO: CTAS com correção de dados"
echo "----------------------------------------------------"
echo "Para corrigir, criamos uma nova tabela padronizando os arquivos."
echo "Nota: Em cenários reais, usaríamos uma View ou Spark para ler com 'mergeSchema'."

# No Trino/Hive, se o cast direto falhar por causa do tipo físico do Parquet, 
# a melhor saída é reescrever os dados via Spark ou usar Glue Crawler para atualizar o schema do arquivo.
# Aqui simulamos a correção via CTAS forçando a leitura.

run_trino "DROP TABLE IF EXISTS hive.default.metrics_fixed;"

echo "Criando tabela de destino padronizada..."
# No Trino local, se ele se recusar a ler o arquivo decimal como double, 
# o passo de limpeza manual (deletar os arquivos problemáticos) ou re-upload costuma ser necessário.
# Mas aqui demonstraremos o conceito de isolar os dados bons.

run_trino "CREATE TABLE hive.default.metrics_fixed WITH (format = 'PARQUET', external_location = 's3a://metrics-bucket/fixed-data/') AS 
SELECT id, value FROM hive.default.metrics WHERE id <= 3;" # Apenas os dados originais que ainda são compatíveis

echo "Resultado da tabela (apenas dados recuperados):"
run_trino "SELECT * FROM hive.default.metrics_fixed;"

echo "POC Finalizada."
