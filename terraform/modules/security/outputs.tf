output "alb_security_group_id" {
  description = "Security Group ID for the ALB"
  value       = aws_security_group.alb.id
}

output "app_security_group_id" {
  description = "Security Group ID for the app tier"
  value       = aws_security_group.app.id
}

output "data_security_group_id" {
  description = "Security Group ID for the data tier"
  value       = aws_security_group.data.id
}

output "management_security_group_id" {
  description = "Security Group ID for the management tier"
  value       = aws_security_group.management.id
}

output "guardduty_detector_id" {
  description = "GuardDuty Detector ID (null if not enabled)"
  value       = length(aws_guardduty_detector.this) > 0 ? aws_guardduty_detector.this[0].id : null
}

output "waf_web_acl_arn" {
  description = "ARN of the WAF v2 Web ACL"
  value       = null   # WAF lives in privatelink module; surfaced through root outputs
}

output "alarm_sns_topic_arn" {
  description = "ARN of the SNS topic for network alarms"
  value       = aws_sns_topic.alarms.arn
}

output "config_s3_bucket" {
  description = "S3 bucket name for AWS Config snapshots (null if not enabled)"
  value       = length(aws_s3_bucket.config) > 0 ? aws_s3_bucket.config[0].bucket : null
}
