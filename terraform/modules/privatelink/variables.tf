variable "environment" {
  type = string
}

variable "service_vpc_id" {
  type = string
}

variable "service_public_subnet_ids" {
  description = "Public subnets for ALB"
  type        = list(string)
}

variable "service_private_subnet_ids" {
  description = "Private subnets for NLB (PrivateLink backing)"
  type        = list(string)
}

variable "acm_certificate_arn" {
  description = "ACM certificate ARN for ALB HTTPS listener"
  type        = string
}

variable "app_port" {
  description = "App tier port (ALB and NLB target groups)"
  type        = number
  default     = 8080
}

variable "alb_security_group_id" {
  description = "Security Group ID for the ALB (from security module)"
  type        = string
}

variable "app_security_group_id" {
  description = "Security Group ID for the app tier (from security module)"
  type        = string
}

variable "privatelink_customers" {
  description = "AWS account IDs allowed to create VPC Endpoints to the Endpoint Service"
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
