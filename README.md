# Athena/Glue Parquet Schema Evolution Inconsistency POC

Este POC demonstra uma inconsistência comum em Amazon Athena e AWS Glue: quando o schema de uma tabela Parquet é alterado de `DOUBLE` para `DECIMAL`, e depois sofre rollback.

## O Problema

Arquivos Parquet embutem seu próprio schema (metadados físicos), enquanto o Glue Data Catalog mantém o schema lógico da tabela. Quando há um mismatch entre o arquivo no S3 e o catálogo, a leitura falha.

### Cenário de Falha (Simulado)

```mermaid
sequenceDiagram
    participant S3 as MinIO (S3)
    participant Meta as Hive Metastore
    participant Engine as Trino (Athena)

    Note over S3, Engine: Estado Inicial (Saudável)
    S3->>S3: Upload v1 (DOUBLE)
    Meta->>Meta: Tabela Definida como DOUBLE
    Engine->>S3: Query SELECT
    S3-->>Engine: Retorna Dados OK

    Note over S3, Engine: Mudança Crítica (Quebra)
    Meta->>Meta: ALTER TABLE para DECIMAL
    S3->>S3: Upload v2 (DECIMAL)
    Engine->>S3: Query SELECT
    S3-->>Engine: ERRO: Mismatch (Arquivo v1 é DOUBLE, Tabela espera DECIMAL)

    Note over S3, Engine: Rollback (Inconsistência Persistente)
    Meta->>Meta: ROLLBACK para DOUBLE
    Engine->>S3: Query SELECT
    S3-->>Engine: ERRO: Mismatch (Arquivo v2 é DECIMAL, Tabela espera DOUBLE)
```

## Infraestrutura Local

- **Trino v435**: Engine SQL (simulando Athena).
- **MinIO**: Storage compatível com S3.
- **Hive Metastore (File-based)**: Simula o AWS Glue Catalog.
- **Python (PyArrow)**: Gera os arquivos Parquet com tipos físicos distintos.

## Como Executar

Certifique-se de ter Docker e Docker Compose instalados.

```bash
./run_simulation.sh
```

### O que o script faz:

1.  **Geração de Dados**: Cria arquivos Parquet reais com tipos `double` e `fixed_len_byte_array` (decimal).
2.  **Setup de Infra**: Sobe Trino e MinIO com configurações de compatibilidade (`hive.parquet.use-column-names=true`).
3.  **Simulação de Ciclo de Vida**:
    - Cria tabela como `DOUBLE` e valida leitura.
    - Altera para `DECIMAL` e mostra a falha de leitura dos arquivos antigos.
    - Faz Rollback para `DOUBLE` e mostra a falha de leitura dos arquivos novos.
4.  **Demonstração de Recuperação**: Usa um `CTAS` (Create Table As Select) para isolar/corrigir os dados compatíveis.

## Soluções Recomendadas (Arquitetural)

1.  **Formatos de Tabela Modernos**: Usar **Apache Iceberg** ou **Delta Lake**, que gerenciam a evolução de schema no nível do arquivo, evitando mismatches com o catálogo.
2.  **Views com Cast**: Em vez de mudar o schema da tabela base, criar uma View que faz o `CAST` ou `TRY_CAST` para garantir compatibilidade retroativa.
3.  **Sanitização via Spark**: Jobs de ETL que leem com `mergeSchema=true` para padronizar arquivos inconsistentes antes de sobrescrever a tabela principal.

```mermaid
graph LR
    A[Arquivos DOUBLE] --> D[Tabela Unificada]
    B[Arquivos DECIMAL] --> D
    D --> E{Solução}
    E --> F[CTAS com CAST]
    E --> G[View com TRY_CAST]
    E --> H[Migration para Iceberg]
```
