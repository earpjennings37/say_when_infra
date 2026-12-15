output "photo_bucket_name" {
  description = "Name of the S3 bucket containing temporary photo uploads"
  value       = aws_s3_bucket.photos.id
}

output "photo_bucket_arn" {
  description = "ARN of the S3 bucket containing temporary photo uploads"
  value       = aws_s3_bucket.photos.arn
}

output "photo_object_prefix" {
  description = "S3 prefix under which photos are uploaded"
  value       = var.photo_object_prefix
}

output "photo_events_queue_name" {
  description = "Name of the photo event queue"
  value       = aws_sqs_queue.photo_events.name
}

output "photo_events_queue_url" {
  description = "URL of the photo event queue"
  value       = aws_sqs_queue.photo_events.url
}

output "photo_events_queue_arn" {
  description = "ARN of the photo event queue"
  value       = aws_sqs_queue.photo_events.arn
}

output "photo_events_dlq_name" {
  description = "Name of the photo event dead-letter queue"
  value       = aws_sqs_queue.photo_events_dlq.name
}

output "photo_events_dlq_url" {
  description = "URL of the photo event dead-letter queue"
  value       = aws_sqs_queue.photo_events_dlq.url
}

output "photo_events_dlq_arn" {
  description = "ARN of the photo event dead-letter queue"
  value       = aws_sqs_queue.photo_events_dlq.arn
}