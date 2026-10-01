resource "aws_s3_bucket" "lake" {
  for_each = var.camadas

  bucket        = "${var.prefixo}-lake-${each.key}"
  force_destroy = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lake" {
  for_each = aws_s3_bucket.lake

  bucket = each.value.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "lake" {
  for_each = aws_s3_bucket.lake

  bucket = each.value.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_glue_catalog_database" "lake" {
  name = replace("${var.prefixo}_lake", "-", "_")
}

resource "aws_athena_workgroup" "lake" {
  name          = "${var.prefixo}-wg"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.limite_bytes_scan

    result_configuration {
      output_location = "s3://${aws_s3_bucket.lake["athena-results"].id}/"
    }
  }
}
