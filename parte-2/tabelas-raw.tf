resource "aws_glue_catalog_table" "raw_documentos" {
  name          = "raw_documentos"
  database_name = module.lake.glue_database
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "skip.header.line.count" = "1"
  }

  storage_descriptor {
    location      = "s3://${module.lake.buckets["raw"]}/documentos/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
    }

    columns {
      name = "id_documento"
      type = "string"
    }
    columns {
      name = "id_mensagem"
      type = "string"
    }
    columns {
      name = "recebido_em"
      type = "string"
    }
    columns {
      name = "tipo_documento"
      type = "string"
    }
    columns {
      name = "codigo"
      type = "string"
    }
    columns {
      name = "numero_documento"
      type = "string"
    }
    columns {
      name = "valor"
      type = "string"
    }
    columns {
      name = "vencimento"
      type = "string"
    }
    columns {
      name = "data_emissao"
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
      name = "cnpj_pagador"
      type = "string"
    }
    columns {
      name = "canal"
      type = "string"
    }
  }
}

resource "aws_glue_catalog_table" "raw_fornecedores" {
  name          = "raw_fornecedores"
  database_name = module.lake.glue_database
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "skip.header.line.count" = "1"
  }

  storage_descriptor {
    location      = "s3://${module.lake.buckets["raw"]}/fornecedores/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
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
      name = "tem_pix"
      type = "string"
    }
    columns {
      name = "categoria"
      type = "string"
    }
  }
}

resource "aws_glue_catalog_table" "raw_pagadores" {
  name          = "raw_pagadores"
  database_name = module.lake.glue_database
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "skip.header.line.count" = "1"
  }

  storage_descriptor {
    location      = "s3://${module.lake.buckets["raw"]}/pagadores/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
    }

    columns {
      name = "cnpj_pagador"
      type = "string"
    }
    columns {
      name = "nome_filial"
      type = "string"
    }
  }
}
