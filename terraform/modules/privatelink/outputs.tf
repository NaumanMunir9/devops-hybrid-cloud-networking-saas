output "alb_arn" {
  description = "ARN of the Application Load Balancer"
  value       = aws_lb.alb.arn
}

output "alb_dns_name" {
  description = "DNS name of the ALB (CNAME target for Route53)"
  value       = aws_lb.alb.dns_name
}

output "alb_zone_id" {
  description = "Hosted Zone ID of the ALB (for Route53 alias records)"
  value       = aws_lb.alb.zone_id
}

output "nlb_arn" {
  description = "ARN of the Network Load Balancer (PrivateLink backing)"
  value       = aws_lb.nlb.arn
}

output "nlb_dns_name" {
  description = "DNS name of the NLB (internal — not customer-facing directly)"
  value       = aws_lb.nlb.dns_name
}

output "endpoint_service_name" {
  description = "PrivateLink Endpoint Service name — share this with customer AWS accounts"
  value       = aws_vpc_endpoint_service.this.service_name
}

output "endpoint_service_arn" {
  description = "ARN of the PrivateLink Endpoint Service"
  value       = aws_vpc_endpoint_service.this.arn
}

output "endpoint_service_id" {
  description = "ID of the PrivateLink Endpoint Service"
  value       = aws_vpc_endpoint_service.this.id
}

output "waf_web_acl_arn" {
  description = "ARN of the WAF v2 Web ACL (also used by security module output)"
  value       = aws_wafv2_web_acl.this.arn
}

output "app_target_group_arn" {
  description = "ARN of the ALB App Target Group"
  value       = aws_lb_target_group.app.arn
}

output "alb_logs_bucket" {
  description = "S3 bucket name for ALB access logs"
  value       = aws_s3_bucket.alb_logs.bucket
}
