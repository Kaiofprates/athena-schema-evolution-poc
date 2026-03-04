import pandas as pd
import pyarrow as pa
import pyarrow.parquet as pq
import os
from decimal import Decimal

# Create data directory
os.makedirs('data/v1_double', exist_ok=True)
os.makedirs('data/v2_decimal', exist_ok=True)

# V1: Data as DOUBLE
df1 = pd.DataFrame({'id': [1, 2, 3], 'value': [10.5, 20.7, 30.1]})
table1 = pa.Table.from_pandas(df1)
pq.write_table(table1, 'data/v1_double/part1.parquet')

# V2: Data as DECIMAL (simulating the "someone changed it" moment)
# We'll use a schema that forces Decimal128
schema2 = pa.schema([
    ('id', pa.int64()),
    ('value', pa.decimal128(10, 2))
])
df2 = pd.DataFrame({'id': [4, 5], 'value': [pd.NA, pd.NA]}) # Empty-ish for simplicity or just values
# Manually create table with decimal
data2 = [
    pa.array([4, 5], type=pa.int64()),
    pa.array([Decimal("40.20"), Decimal("50.80")], type=pa.decimal128(10, 2))
]
table2 = pa.Table.from_arrays(data2, schema=schema2)
pq.write_table(table2, 'data/v2_decimal/part2.parquet')

print("Parquet files generated.")
