output "buckets" {
  description = "Nome do bucket de cada camada"
  value       = { for camada, b in aws_s3_bucket.lake : camada => b.id }
}

output "glue_database" {
  value = aws_glue_catalog_database.lake.name
}

output "athena_workgroup" {
  value = aws_athena_workgroup.lake.name
}