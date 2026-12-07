data "aws_caller_identity" "current" {}

# ALB access logs: who requested what, when, and which web server answered.
module "alb_logs_bucket" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.18.0"

  # Bucket names are global. The account ID keeps this one unique without a random suffix.
  bucket = "${local.name}-alb-logs-${data.aws_caller_identity.current.account_id}"

  # Lets terraform destroy remove the bucket together with its logs. Fine for a PoC,
  # but it also means a destroy is not recoverable. See the runbook in the README.
  force_destroy = true

  # No public access of any kind, and ACLs disabled.
  block_public_acls        = true
  block_public_policy      = true
  ignore_public_acls       = true
  restrict_public_buckets  = true
  control_object_ownership = true
  object_ownership         = "BucketOwnerEnforced"

  # Versioning keeps overwritten or deleted log objects recoverable.
  versioning = {
    enabled = true
  }

  # ALB access logs only support S3-managed keys (SSE-S3).
  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }

  # Bucket policy: only the ELB log delivery service can write, and every request
  # must use TLS 1.2 or later.
  attach_elb_log_delivery_policy        = true
  attach_deny_insecure_transport_policy = true
  attach_require_latest_tls_policy      = true

  lifecycle_rule = [
    {
      id      = "expire-alb-logs"
      enabled = true
      filter = {
        prefix = "alb/"
      }
      expiration = {
        days = 90
      }
      noncurrent_version_expiration = {
        noncurrent_days = 30
      }
      abort_incomplete_multipart_upload_days = 7
    }
  ]
}
