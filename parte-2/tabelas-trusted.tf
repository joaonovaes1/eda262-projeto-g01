resource "aws_glue_catalog_table" "trusted_pagamentos" {
  name          = "trusted_pagamentos"
  database_name = module.lake.glue_database
  table_type    = "EXTERNAL_TABLE"
  description   = "Grao: 1 linha = 1 pagamento (boleto + nota conciliados, ou documento avulso). Chave: id_pagamento. Particao: semana_vencimento."

  parameters = {
    "classification"      = "parquet"
    "parquet.compression" = "SNAPPY"
  }

  storage_descriptor {
    location      = "s3://${module.lake.buckets["trusted"]}/pagamentos/"
    input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
    }

    columns {
      name = "id_pagamento"
      type = "string"
    }
    columns {
      name = "linha_digitavel"
      type = "string"
    }
    columns {
      name = "chave_nota"
      type = "string"
    }
    columns {
      name = "forma_pagamento"
      type = "string"
    }
    columns {
      name = "cnpj_pagador"
      type = "string"
    }
    columns {
      name = "cnpj_fornecedor"
      type = "string"
    }
    columns {
      name = "nome_fornecedor"
      type = "string"
    }
    columns {
      name = "categoria_fornecedor"
      type = "string"
    }
    columns {
      name = "valor"
      type = "decimal(12,2)"
    }
    columns {
      name = "vencimento"
      type = "date"
    }
    columns {
      name = "estado"
      type = "string"
    }
    columns {
      name = "qtd_documentos"
      type = "int"
    }
    columns {
      name = "primeiro_recebido_em"
      type = "timestamp"
    }
    columns {
      name = "canal_entrada"
      type = "string"
    }
  }

  # Uma pasta por semana: pagamentos/semana_vencimento=AAAA-MM-DD/.
  # As particoes sao registradas no Glue pelo proprio INSERT INTO da carga
  # e somem junto com a tabela no destroy.
  partition_keys {
    name = "semana_vencimento"
    type = "date"
  }
}
