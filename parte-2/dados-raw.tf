# CSVs gerados por gerador/gerar.py (rodar antes do plan/apply).
# Cada fonte vai para a pasta da sua tabela raw.
locals {
  fontes_raw = ["documentos", "fornecedores", "pagadores"]
}

resource "aws_s3_object" "raw" {
  for_each = toset(local.fontes_raw)

  bucket       = module.lake.buckets["raw"]
  key          = "${each.key}/${each.key}.csv"
  source       = "${path.module}/../dados/raw/${each.key}/${each.key}.csv"
  source_hash  = filemd5("${path.module}/../dados/raw/${each.key}/${each.key}.csv")
  content_type = "text/csv"
}
