variable "name" {
  description = "Name prefix for TGW resources"
  type        = string
}

variable "bgp_asn" {
  description = "BGP ASN for the Transit Gateway (AWS side)"
  type        = number
  default     = 64512
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "hub_vpc_id" {
  type = string
}

variable "hub_subnet_ids" {
  description = "Subnet IDs in the Hub VPC for TGW attachment"
  type        = list(string)
}

variable "hub_route_table_ids" {
  description = "Route table IDs in the Hub VPC to inject TGW routes"
  type        = list(string)
}

variable "hub_vpc_cidr" {
  description = "CIDR of Hub VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "service_vpc_id" {
  type = string
}

variable "service_subnet_ids" {
  description = "Subnet IDs in the Service VPC for TGW attachment"
  type        = list(string)
}

variable "service_route_table_ids" {
  description = "Route table IDs in the Service VPC to inject TGW routes"
  type        = list(string)
}

variable "service_vpc_cidr" {
  description = "CIDR of Service VPC"
  type        = string
  default     = "10.1.0.0/16"
}

variable "management_vpc_id" {
  type = string
}

variable "management_subnet_ids" {
  description = "Subnet IDs in the Management VPC for TGW attachment"
  type        = list(string)
}

variable "management_route_table_ids" {
  description = "Route table IDs in the Management VPC to inject TGW routes"
  type        = list(string)
}

variable "management_vpc_cidr" {
  description = "CIDR of Management VPC"
  type        = string
  default     = "10.2.0.0/16"
}

variable "customer_vpn_configs" {
  description = "Customer VPN configs (name, bgp_asn, public_ip, cidr_range)"
  type = list(object({
    name       = string
    bgp_asn    = number
    public_ip  = string
    cidr_range = string
  }))
  default = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
