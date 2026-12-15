resource "aws_s3_bucket_notification" "photo_events" {
  bucket = aws_s3_bucket.photos.id

  queue {
    id = "send-photo-created-events-to-sqs"

    queue_arn = aws_sqs_queue.photo_events.arn

    events = [
      "s3:ObjectCreated:*"
    ]

    filter_prefix = var.photo_object_prefix
  }

  # S3 validates the destination when the notification is created.
  # The SQS resource policy must exist before that validation occurs.
  depends_on = [
    aws_sqs_queue_policy.photo_events
  ]
}