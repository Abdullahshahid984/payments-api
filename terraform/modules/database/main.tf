# One table per environment. Key = Idempotency-Key, so a conditional put gives
# us race-free idempotency (see app/src/store.js).
resource "aws_dynamodb_table" "payments" {
  name         = "${var.name}-payments"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "idempotencyKey"

  attribute {
    name = "idempotencyKey"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true # AWS managed key. Swap for a customer managed KMS key if policy requires it.
  }

  deletion_protection_enabled = var.deletion_protection
}
