variable "environment" {
  type = string
}

variable "hub_vpc_id" {
  description = "Hub VPC ID — VGW is attached here"
  type        = string
}

variable "hub_public_subnet_ids" {
  description = "Public subnet IDs in Hub VPC (VGW ENIs)"
  type        = list(string)
}

variable "hub_route_table_ids" {
  description = "Route table IDs in Hub VPC to enable VGW route propagation"
  type        = list(string)
}

variable "transit_gateway_id" {
  description = "Transit Gateway ID (for future TGW VPN attachment if migrating from VGW)"
  type        = string
  default     = ""
}

variable "customer_vpn_configs" {
  description = "Site-to-Site VPN customer definitions"
  type = list(object({
    name       = string
    bgp_asn    = number
    public_ip  = string
    cidr_range = string
  }))
  default = []
}

variable "client_vpn_cidr" {
  description = "CIDR block for Client VPN (172.16.0.0/22 — non-overlapping)"
  type        = string
  default     = "172.16.0.0/22"
}

variable "client_vpn_server_cert_arn" {
  description = "ACM certificate ARN for Client VPN server (mTLS)"
  type        = string
  default     = ""
}

variable "client_vpn_root_cert_arn" {
  description = "ACM certificate ARN for Client VPN CA (mTLS root)"
  type        = string
  default     = ""
}

variable "service_vpc_id" {
  description = "Service VPC ID (Client VPN associations here)"
  type        = string
}

variable "service_vpc_cidr" {
  description = "Service VPC CIDR (Client VPN authorization rule)"
  type        = string
  default     = "10.1.0.0/16"
}

variable "management_vpc_cidr" {
  description = "Management VPC CIDR (Client VPN authorization rule)"
  type        = string
  default     = "10.2.0.0/16"
}

variable "service_private_subnet_ids" {
  description = "Private subnet IDs in Service VPC for Client VPN network associations"
  type        = list(string)
}

variable "alarm_sns_arn" {
  description = "SNS topic ARN for VPN tunnel down alarms (empty = no alarm action)"
  type        = string
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}
