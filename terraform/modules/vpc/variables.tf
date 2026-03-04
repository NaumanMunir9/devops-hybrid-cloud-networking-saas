variable "name" {
  description = "Name prefix for all resources in this VPC"
  type        = string
}

variable "cidr_block" {
  description = "CIDR block for the VPC"
  type        = string
}

variable "azs" {
  description = "List of Availability Zones to use"
  type        = list(string)
}

variable "vpc_type" {
  description = "VPC role: hub | service | management"
  type        = string
  default     = "service"
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for public subnets (one per AZ)"
  type        = list(string)
  default     = []
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for private (app tier) subnets (one per AZ)"
  type        = list(string)
  default     = []
}

variable "data_subnet_cidrs" {
  description = "CIDR blocks for data tier subnets (one per AZ)"
  type        = list(string)
  default     = []
}

variable "enable_nat_gateway" {
  description = "Create NAT Gateways for private subnet internet access (one per AZ)"
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "Enable VPC Flow Logs → CloudWatch Logs"
  type        = bool
  default     = true
}

variable "flow_log_retention_days" {
  description = "CloudWatch Logs retention for VPC Flow Logs"
  type        = number
  default     = 90
}

variable "enable_ssm_endpoints" {
  description = "Create SSM, SSMMessages, EC2Messages Interface Endpoints (required for Session Manager)"
  type        = bool
  default     = false
}

variable "enable_secretsmanager_endpoint" {
  description = "Create Secrets Manager Interface Endpoint"
  type        = bool
  default     = false
}

variable "enable_s3_gateway_endpoint" {
  description = "Create S3 Gateway Endpoint (free, avoids NAT for S3 traffic)"
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
