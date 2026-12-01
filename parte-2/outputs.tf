output "buckets" {
  description = "Bucket de cada camada do lake"
  value       = module.lake.buckets
}

output "glue_database" {
  value = module.lake.glue_database
}

output "athena_workgroup" {
  value = module.lake.athena_workgroup
}

output "tabelas" {
  description = "Tabelas do Glue Data Catalog"
  value = [
    aws_glue_catalog_table.raw_documentos.name,
    aws_glue_catalog_table.raw_fornecedores.name,
    aws_glue_catalog_table.raw_pagadores.name,
    aws_glue_catalog_table.trusted_pagamentos.name,
    aws_glue_catalog_table.refined_contas_a_pagar.name,
  ]
}

output "papeis" {
  description = "ARN dos papeis por camada (analista: refined; engenheiro: todas)"
  value       = { for nome, p in aws_iam_role.papel : nome => p.arn }
}
