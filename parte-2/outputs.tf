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
