variable "aws_region" {
  description = "AWS region in which the data resources are created"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name applied to resource tags"
  type        = string
  default     = "homelab"
}

variable "photo_bucket_name" {
  description = "Globally unique name for the photo upload S3 bucket"
  type        = string

  validation {
    condition = (
      startswith(var.photo_bucket_name, "say-when-") &&
      length(var.photo_bucket_name) >= 3 &&
      length(var.photo_bucket_name) <= 63
    )

    error_message = "The bucket name must begin with say-when- and contain between 3 and 63 characters."
  }
}

variable "allowed_cors_origins" {
  description = "HTTPS origins allowed to upload photos using presigned POST requests"
  type        = list(string)

  validation {
    condition = alltrue([
      for origin in var.allowed_cors_origins :
      startswith(origin, "https://")
    ])

    error_message = "Every production CORS origin must begin with https://."
  }
}

variable "photo_object_prefix" {
  description = "S3 object prefix used for uploaded photos"
  type        = string
  default     = "photos/"
}

variable "photo_expiration_days" {
  description = "Number of days uploaded photos remain in S3"
  type        = number
  default     = 30

  validation {
    condition     = var.photo_expiration_days > 0
    error_message = "Photo expiration must be greater than zero days."
  }
}

variable "queue_name" {
  description = "Name of the SQS queue receiving S3 object-created events"
  type        = string
  default     = "say-when-photo-events"
}

variable "dead_letter_queue_name" {
  description = "Name of the dead-letter queue"
  type        = string
  default     = "say-when-photo-events-dlq"
}

variable "results_table_name" {
  description = "Name of the DynamoDB table holding chore photo verdicts"
  type        = string
  default     = "say-when-chore-results"

  validation {
    condition     = startswith(var.results_table_name, "say-when-")
    error_message = "The table name must begin with say-when- (the data role is scoped to say-when-*)."
  }
}