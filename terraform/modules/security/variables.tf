variable "environment" {
  type = string
}

variable "service_vpc_id" {
  type = string
}

variable "management_vpc_id" {
  type = string
}

variable "hub_vpc_id" {
  type = string
}

variable "service_public_subnet_cidrs" {
  type    = list(string)
  default = []
}

variable "service_private_subnet_cidrs" {
  description = "Service VPC private subnet CIDRs — added to app SG as allowed NLB source"
  type        = list(string)
  default     = []
}

variable "service_data_subnet_cidrs" {
  type    = list(string)
  default = []
}

variable "management_private_subnet_cidrs" {
  type    = list(string)
  default = []
}

variable "management_vpc_cidr" {
  type    = string
  default = "10.2.0.0/16"
}

variable "client_vpn_cidr" {
  description = "Client VPN pool CIDR — allowed source in app and mgmt SGs"
  type        = string
  default     = "172.16.0.0/22"
}

variable "app_port" {
  type    = number
  default = 8080
}

variable "hub_flow_log_group_name" {
  description = "CloudWatch Log Group name for Hub VPC Flow Logs"
  type        = string
  default     = ""
}

variable "service_flow_log_group_name" {
  description = "CloudWatch Log Group name for Service VPC Flow Logs"
  type        = string
  default     = ""
}

variable "management_flow_log_group_name" {
  description = "CloudWatch Log Group name for Management VPC Flow Logs"
  type        = string
  default     = ""
}

variable "alarm_sns_email" {
  description = "Email for alarm SNS subscriptions"
  type        = string
  default     = ""
}

variable "alarm_sns_arn" {
  description = "External SNS ARN (if provided, used instead of creating a new topic)"
  type        = string
  default     = ""
}

variable "enable_guardduty" {
  type    = bool
  default = true
}

variable "enable_aws_config" {
  type    = bool
  default = true
}

variable "tags" {
  type    = map(string)
  default = {}
}
