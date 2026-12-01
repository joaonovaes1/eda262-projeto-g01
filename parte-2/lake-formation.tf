# Permissao por camada via Lake Formation.
#
# Dois papeis (crachas):
#   analista   -> le so a refined (a resposta pronta para o negocio)
#   engenheiro -> le raw, trusted e refined (o pipeline)
#
# A permissao fica em duas travas:
#   1. Lake Formation (catalogo): quem pode consultar cada tabela
#   2. IAM (S3): de qual bucket o papel pode ler o arquivo
#
# Fora de proposito:
#   - aws_lakeformation_data_lake_settings: configura a CONTA inteira e
#     substitui a lista de administradores (conta compartilhada entre grupos)
#   - aws_lakeformation_resource (registrar bucket): gravar no bucket passaria
#     a exigir DATA_LOCATION_ACCESS, concedido so pelo administrador da conta

data "aws_caller_identity" "atual" {}

# ARN de quem roda o apply. Se for uma sessao de role, devolve o ARN da role
# (um ARN de sessao nao vale como principal na trust policy).
data "aws_iam_session_context" "atual" {
  arn = data.aws_caller_identity.atual.arn
}

locals {
  conta = data.aws_caller_identity.atual.account_id

  # Camadas (buckets) que cada papel pode ler no S3
  camadas_por_papel = {
    analista   = ["refined"]
    engenheiro = ["raw", "trusted", "refined"]
  }

  # Tabelas que o engenheiro pode consultar (todas as camadas)
  tabelas_engenheiro = {
    raw_documentos         = aws_glue_catalog_table.raw_documentos.name
    raw_fornecedores       = aws_glue_catalog_table.raw_fornecedores.name
    raw_pagadores          = aws_glue_catalog_table.raw_pagadores.name
    trusted_pagamentos     = aws_glue_catalog_table.trusted_pagamentos.name
    refined_contas_a_pagar = aws_glue_catalog_table.refined_contas_a_pagar.name
  }
}

# ---------------------------------------------------------------------------
# Peca 1: os papeis. So quem rodou o apply pode assumir.
# ---------------------------------------------------------------------------
resource "aws_iam_role" "papel" {
  for_each = local.camadas_por_papel

  name        = "eda262-g01-${each.key}"
  description = "Papel ${each.key}: le as camadas ${join(", ", each.value)}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = data.aws_iam_session_context.atual.issuer_arn }
    }]
  })
}

# ---------------------------------------------------------------------------
# Peca 2: a chave da sala (IAM). Athena no nosso workgroup, leitura do
# catalogo do nosso database e S3 so das camadas do papel.
# ---------------------------------------------------------------------------
resource "aws_iam_role_policy" "papel" {
  for_each = local.camadas_por_papel

  name = "eda262-g01-${each.key}-acesso"
  role = aws_iam_role.papel[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AthenaNoWorkgroupDoGrupo"
        Effect = "Allow"
        Action = [
          "athena:StartQueryExecution",
          "athena:StopQueryExecution",
          "athena:GetQueryExecution",
          "athena:GetQueryResults",
          "athena:GetWorkGroup",
        ]
        Resource = "arn:aws:athena:*:${local.conta}:workgroup/${module.lake.athena_workgroup}"
      },
      {
        Sid    = "CatalogoDoDatabaseDoGrupo"
        Effect = "Allow"
        Action = [
          "glue:GetDatabase",
          "glue:GetTable",
          "glue:GetTables",
          "glue:GetPartition",
          "glue:GetPartitions",
          "glue:BatchGetPartition",
        ]
        Resource = [
          "arn:aws:glue:*:${local.conta}:catalog",
          "arn:aws:glue:*:${local.conta}:database/${module.lake.glue_database}",
          "arn:aws:glue:*:${local.conta}:table/${module.lake.glue_database}/*",
        ]
      },
      {
        Sid      = "LeituraDasCamadasDoPapel"
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:GetObject"]
        Resource = flatten([for c in each.value : ["arn:aws:s3:::${module.lake.buckets[c]}", "arn:aws:s3:::${module.lake.buckets[c]}/*"]])
      },
      {
        Sid    = "ResultadosDoAthena"
        Effect = "Allow"
        Action = [
          "s3:GetBucketLocation",
          "s3:ListBucket",
          "s3:GetObject",
          "s3:PutObject",
          "s3:AbortMultipartUpload",
        ]
        Resource = [
          "arn:aws:s3:::${module.lake.buckets["athena-results"]}",
          "arn:aws:s3:::${module.lake.buckets["athena-results"]}/*",
        ]
      },
    ]
  })
}

# ---------------------------------------------------------------------------
# Peca 3: a portaria (Lake Formation). Concedido por nos, donos das tabelas.
# ---------------------------------------------------------------------------

# Os dois papeis enxergam que o database existe
resource "aws_lakeformation_permissions" "database" {
  for_each = aws_iam_role.papel

  principal   = each.value.arn
  permissions = ["DESCRIBE"]

  database {
    name = module.lake.glue_database
  }
}

# Analista: so a refined
resource "aws_lakeformation_permissions" "analista_refined" {
  principal   = aws_iam_role.papel["analista"].arn
  permissions = ["SELECT", "DESCRIBE"]

  table {
    database_name = module.lake.glue_database
    name          = aws_glue_catalog_table.refined_contas_a_pagar.name
  }
}

# Engenheiro: todas as tabelas, uma permissao por tabela
resource "aws_lakeformation_permissions" "engenheiro" {
  for_each = local.tabelas_engenheiro

  principal   = aws_iam_role.papel["engenheiro"].arn
  permissions = ["SELECT", "DESCRIBE"]

  table {
    database_name = module.lake.glue_database
    name          = each.value
  }
}
