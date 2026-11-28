resource "aws_glue_catalog_table" "refined_contas_a_pagar" {
  name          = "refined_contas_a_pagar"
  database_name = module.lake.glue_database
  table_type    = "EXTERNAL_TABLE"
  description   = "Grao: 1 linha = filial x semana de vencimento x categoria do fornecedor x estado. Resposta da pergunta, ja agregada. Particao: semana_vencimento."

  parameters = {
    "classification"      = "parquet"
    "parquet.compression" = "SNAPPY"
  }

  storage_descriptor {
    location      = "s3://${module.lake.buckets["refined"]}/contas_a_pagar/"
    input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
    }

    columns {
      name    = "cnpj_empresa"
      type    = "string"
      comment = "Raiz do CNPJ (8 digitos), igual na matriz e nas filiais"
    }
    columns {
      name = "nome_empresa"
      type = "string"
    }
    columns {
      name    = "cnpj_filial"
      type    = "string"
      comment = "CNPJ pagador (14 digitos)"
    }
    columns {
      name = "nome_filial"
      type = "string"
    }
    columns {
      name = "categoria_fornecedor"
      type = "string"
    }
    columns {
      name    = "estado"
      type    = "string"
      comment = "conciliado, sem_nota, sem_boleto ou precisa_conferencia"
    }
    columns {
      name    = "situacao"
      type    = "string"
      comment = "conciliado ou pendente (todo estado diferente de conciliado)"
    }
    columns {
      name = "qtd_pagamentos"
      type = "int"
    }
    columns {
      name = "valor_total"
      type = "decimal(15,2)"
    }
  }

  # Mesma particao da trusted: a carga de uma semana le so a pasta dessa semana
  partition_keys {
    name = "semana_vencimento"
    type = "date"
  }
}
