resource "aws_sqs_queue" "photo_events_dlq" {
  name = var.dead_letter_queue_name

  sqs_managed_sse_enabled = true

  # Retain failed events long enough for troubleshooting.
  message_retention_seconds = 1209600

  tags = {
    Name    = var.dead_letter_queue_name
    Purpose = "Failed photo upload events"
  }
}

resource "aws_sqs_queue" "photo_events" {
  name = var.queue_name

  sqs_managed_sse_enabled = true

  visibility_timeout_seconds = 30
  message_retention_seconds  = 345600
  receive_wait_time_seconds  = 20

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.photo_events_dlq.arn
    maxReceiveCount     = 3
  })

  tags = {
    Name    = var.queue_name
    Purpose = "Photo upload events"
  }
}

resource "aws_sqs_queue_redrive_allow_policy" "photo_events_dlq" {
  queue_url = aws_sqs_queue.photo_events_dlq.id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"

    sourceQueueArns = [
      aws_sqs_queue.photo_events.arn
    ]
  })
}

data "aws_iam_policy_document" "photo_events_queue" {
  statement {
    sid    = "AllowS3PhotoEvents"
    effect = "Allow"

    principals {
      type = "Service"

      identifiers = [
        "s3.amazonaws.com"
      ]
    }

    actions = [
      "sqs:SendMessage"
    ]

    resources = [
      aws_sqs_queue.photo_events.arn
    ]

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"

      values = [
        aws_s3_bucket.photos.arn
      ]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"

      values = [
        data.aws_caller_identity.current.account_id
      ]
    }
  }
}

resource "aws_sqs_queue_policy" "photo_events" {
  queue_url = aws_sqs_queue.photo_events.id
  policy    = data.aws_iam_policy_document.photo_events_queue.json
}