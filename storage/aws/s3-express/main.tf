data "aws_region" "current" {}

resource "aws_s3_directory_bucket" "this" {
  bucket          = "${var.name}--${var.availability_zone_id}--x-s3"
  type            = "Directory"
  data_redundancy = "SingleAvailabilityZone"
  force_destroy   = var.force_destroy

  location {
    name = var.availability_zone_id
    type = "AvailabilityZone"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  count  = var.kms_key_arn == null ? 0 : 1
  bucket = aws_s3_directory_bucket.this.bucket

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count  = var.abort_incomplete_multipart_upload_days == null ? 0 : 1
  bucket = aws_s3_directory_bucket.this.bucket

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_upload_days
    }
  }
}
