# =============================================================================
# Chore verdicts (Fall #6)
#
# One item per checked photo. The checker writes it after Rekognition
# looks at the photo; the app reads it so the upload page can show the
# verdict. Lives in say_when_data so verdicts survive every teardown.
#
# Item shape:
#   chore_id   (S, partition key)  rake-leaves
#   photo_key  (S, sort key)       photos/rake-leaves/<uuid>.jpg
#   verdict    (S)                 PASS | FAIL
#   labels     (L)                 what Rekognition saw, with confidence
#   checked_at (N)                 epoch seconds
#   expires_at (N)                 epoch seconds, checked_at + 30 days
#
# Sources:
# https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/dynamodb_table
# https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/TTL.html
# https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/PointInTimeRecovery.html
# =============================================================================

resource "aws_dynamodb_table" "chore_results" {
  name         = var.results_table_name
  billing_mode = "PAY_PER_REQUEST"

  hash_key  = "chore_id"
  range_key = "photo_key"

  # Only key attributes are declared; the rest of an item is free-form.
  attribute {
    name = "chore_id"
    type = "S"
  }

  attribute {
    name = "photo_key"
    type = "S"
  }

  # A verdict expires with its photo (30 days). TTL deletes are free.
  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  # Restore to any second in the last 35 days.
  point_in_time_recovery {
    enabled = true
  }

  # Like force_destroy = false on the bucket.
  deletion_protection_enabled = true

  # Encryption at rest is always on (AWS-owned key); no block needed.

  tags = {
    Name    = var.results_table_name
    Purpose = "Chore photo verdicts"
  }
}