variable "aws_region" {
  description = "AWS region to deploy all networking resources"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Deployment environment (dev / staging / prod)"
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

# ── VPC CIDRs ─────────────────────────────────────────────────────────────────

variable "hub_vpc_cidr" {
  description = "CIDR block for the Hub VPC (Transit Gateway attachment, VGW, Client VPN ENIs)"
  type        = string
  default     = "10.0.0.0/16"
}

variable "service_vpc_cidr" {
  description = "CIDR block for the Service VPC (ALB/WAF, app tier, data tier)"
  type        = string
  default     = "10.1.0.0/16"
}

variable "management_vpc_cidr" {
  description = "CIDR block for the Management VPC (SSM bastion replacement, monitoring)"
  type        = string
  default     = "10.2.0.0/16"
}

variable "client_vpn_cidr" {
  description = "CIDR block assigned to Client VPN endpoint — must not overlap any VPC or customer range"
  type        = string
  default     = "172.16.0.0/22"
}

# ── Customer VPN configs ───────────────────────────────────────────────────────

variable "customer_vpn_configs" {
  description = "List of on-premises/cloud customers to connect via Site-to-Site VPN with BGP"
  type = list(object({
    name       = string  # e.g. "acme-corp"
    bgp_asn    = number  # Customer BGP ASN — must not be 64512 (AWS)
    public_ip  = string  # Customer gateway public IP
    cidr_range = string  # Customer CIDR (informational — propagated via BGP)
  }))
  default = []
}

# ── TLS / ACM ─────────────────────────────────────────────────────────────────

variable "acm_certificate_arn" {
  description = "ARN of ACM certificate for ALB HTTPS listener (TLS 1.3)"
  type        = string
}

variable "client_vpn_server_cert_arn" {
  description = "ARN of ACM certificate for Client VPN server (mTLS)"
  type        = string
  default     = ""
}

variable "client_vpn_root_cert_arn" {
  description = "ARN of ACM certificate for Client VPN CA (mutual TLS root)"
  type        = string
  default     = ""
}

# ── Security ──────────────────────────────────────────────────────────────────

variable "enable_guardduty" {
  description = "Enable GuardDuty (VPC Flow Logs + DNS threat intelligence)"
  type        = bool
  default     = true
}

variable "enable_aws_config" {
  description = "Enable AWS Config for continuous network compliance evaluation"
  type        = bool
  default     = true
}

variable "vpc_flow_log_retention_days" {
  description = "CloudWatch Logs retention in days for VPC Flow Logs"
  type        = number
  default     = 90

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.vpc_flow_log_retention_days)
    error_message = "Must be a valid CloudWatch Logs retention period."
  }
}

variable "alarm_sns_email" {
  description = "Email address for CloudWatch alarm SNS notifications (VPN down, REJECT spike)"
  type        = string
  default     = ""
}

# ── Application ───────────────────────────────────────────────────────────────

variable "app_port" {
  description = "Port the application listens on (ALB → app tier forwarding)"
  type        = number
  default     = 8080
}

variable "privatelink_customers" {
  description = "AWS account IDs allowed to create VPC Endpoints to the PrivateLink Endpoint Service"
  type        = list(string)
  default     = []
}

# ── Tags ──────────────────────────────────────────────────────────────────────

variable "tags" {
  description = "Tags applied to all resources via default_tags provider block"
  type        = map(string)
  default = {
    Project     = "habanero-hybrid-networking"
    ManagedBy   = "terraform"
    CostCenter  = "platform"
    Compliance  = "required"
  }
}
