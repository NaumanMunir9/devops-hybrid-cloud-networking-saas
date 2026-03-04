# ── Transit Gateway ───────────────────────────────────────────────────────────

output "transit_gateway_id" {
  description = "ID of the Transit Gateway (provide to customers for VPN attachment)"
  value       = module.transit_gateway.transit_gateway_id
}

output "transit_gateway_arn" {
  description = "ARN of the Transit Gateway"
  value       = module.transit_gateway.transit_gateway_arn
}

# ── VPCs ──────────────────────────────────────────────────────────────────────

output "hub_vpc_id" {
  description = "ID of the Hub VPC"
  value       = module.hub_vpc.vpc_id
}

output "service_vpc_id" {
  description = "ID of the Service VPC (ALB, app tier, data tier)"
  value       = module.service_vpc.vpc_id
}

output "management_vpc_id" {
  description = "ID of the Management VPC (SSM access only)"
  value       = module.management_vpc.vpc_id
}

output "service_private_subnet_ids" {
  description = "Private (app tier) subnet IDs in the Service VPC"
  value       = module.service_vpc.private_subnet_ids
}

output "service_data_subnet_ids" {
  description = "Data tier subnet IDs in the Service VPC"
  value       = module.service_vpc.data_subnet_ids
}

# ── Load Balancing & PrivateLink ──────────────────────────────────────────────

output "alb_dns_name" {
  description = "ALB DNS name (CNAME to Route53 public record)"
  value       = module.privatelink.alb_dns_name
}

output "alb_arn" {
  description = "ARN of the Application Load Balancer"
  value       = module.privatelink.alb_arn
}

output "nlb_dns_name" {
  description = "NLB DNS name (PrivateLink backing NLB — internal only)"
  value       = module.privatelink.nlb_dns_name
}

output "privatelink_service_name" {
  description = "PrivateLink Endpoint Service name — share with customer AWS accounts"
  value       = module.privatelink.endpoint_service_name
}

output "privatelink_service_arn" {
  description = "ARN of the PrivateLink Endpoint Service"
  value       = module.privatelink.endpoint_service_arn
}

# ── VPN ───────────────────────────────────────────────────────────────────────

output "vpn_gateway_id" {
  description = "Virtual Private Gateway ID (Hub VPC attachment)"
  value       = module.vpn.vpn_gateway_id
}

output "vpn_connection_ids" {
  description = "Map of customer name → Site-to-Site VPN connection ID"
  value       = module.vpn.vpn_connection_ids
}

output "client_vpn_endpoint_id" {
  description = "Client VPN Endpoint ID (distribute with .ovpn profile)"
  value       = module.vpn.client_vpn_endpoint_id
}

output "client_vpn_dns_name" {
  description = "Client VPN DNS name for .ovpn configuration"
  value       = module.vpn.client_vpn_dns_name
}

# ── Security ──────────────────────────────────────────────────────────────────

output "alb_security_group_id" {
  description = "Security Group ID for the ALB (WAF-fronted, port 443 only)"
  value       = module.security.alb_security_group_id
}

output "app_security_group_id" {
  description = "Security Group ID for the app tier"
  value       = module.security.app_security_group_id
}

output "data_security_group_id" {
  description = "Security Group ID for the data tier"
  value       = module.security.data_security_group_id
}

output "guardduty_detector_id" {
  description = "GuardDuty Detector ID (null if enable_guardduty = false)"
  value       = module.security.guardduty_detector_id
}

output "waf_web_acl_arn" {
  description = "ARN of the WAF v2 Web ACL associated to the ALB"
  value       = module.security.waf_web_acl_arn
}

# ── Monitoring ────────────────────────────────────────────────────────────────

output "flow_log_group_names" {
  description = "CloudWatch Log Group names for VPC Flow Logs (hub / service / management)"
  value = {
    hub        = module.hub_vpc.flow_log_group_name
    service    = module.service_vpc.flow_log_group_name
    management = module.management_vpc.flow_log_group_name
  }
}

output "alarm_sns_topic_arn" {
  description = "SNS Topic ARN for CloudWatch network alarms"
  value       = module.security.alarm_sns_topic_arn
}

# ── Account ───────────────────────────────────────────────────────────────────

output "aws_account_id" {
  description = "AWS Account ID where resources are deployed"
  value       = data.aws_caller_identity.current.account_id
}

output "aws_region" {
  description = "AWS Region"
  value       = var.aws_region
}
