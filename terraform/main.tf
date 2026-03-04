data "aws_caller_identity" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs        = slice(data.aws_availability_zones.available.names, 0, 3)
  account_id = data.aws_caller_identity.current.account_id

  common_tags = merge(var.tags, {
    Environment = var.environment
    Region      = var.aws_region
  })
}

# ── VPCs ──────────────────────────────────────────────────────────────────────

module "hub_vpc" {
  source = "./modules/vpc"

  name       = "${var.environment}-hub"
  cidr_block = var.hub_vpc_cidr
  azs        = local.azs
  vpc_type   = "hub"

  # Hub VPC: public subnets only (NAT GW for Client VPN outbound, VGW attachment)
  public_subnet_cidrs  = [for i, az in local.azs : cidrsubnet(var.hub_vpc_cidr, 8, i)]
  private_subnet_cidrs = []
  data_subnet_cidrs    = []

  enable_nat_gateway          = true
  enable_flow_logs            = true
  flow_log_retention_days     = var.vpc_flow_log_retention_days

  tags = local.common_tags
}

module "service_vpc" {
  source = "./modules/vpc"

  name       = "${var.environment}-service"
  cidr_block = var.service_vpc_cidr
  azs        = local.azs
  vpc_type   = "service"

  # 3-tier: public (ALB/NAT), app (workloads), data (RDS/cache)
  public_subnet_cidrs  = [for i, az in local.azs : cidrsubnet(var.service_vpc_cidr, 8, i)]
  private_subnet_cidrs = [for i, az in local.azs : cidrsubnet(var.service_vpc_cidr, 8, i + 10)]
  data_subnet_cidrs    = [for i, az in local.azs : cidrsubnet(var.service_vpc_cidr, 8, i + 20)]

  enable_nat_gateway          = true
  enable_flow_logs            = true
  flow_log_retention_days     = var.vpc_flow_log_retention_days

  # VPC Interface Endpoints (no data egress through NAT for AWS services)
  enable_ssm_endpoints        = true
  enable_secretsmanager_endpoint = true

  # S3 Gateway Endpoint (free, no NAT data-transfer charges)
  enable_s3_gateway_endpoint  = true

  tags = local.common_tags
}

module "management_vpc" {
  source = "./modules/vpc"

  name       = "${var.environment}-management"
  cidr_block = var.management_vpc_cidr
  azs        = local.azs
  vpc_type   = "management"

  # Management VPC: private subnets only (no public subnets — SSM only)
  public_subnet_cidrs  = []
  private_subnet_cidrs = [for i, az in local.azs : cidrsubnet(var.management_vpc_cidr, 8, i)]
  data_subnet_cidrs    = []

  enable_nat_gateway          = false
  enable_flow_logs            = true
  flow_log_retention_days     = var.vpc_flow_log_retention_days

  # SSM endpoints essential for no-bastion access
  enable_ssm_endpoints        = true

  tags = local.common_tags
}

# ── Transit Gateway ───────────────────────────────────────────────────────────

module "transit_gateway" {
  source = "./modules/transit-gateway"

  name        = "${var.environment}-tgw"
  bgp_asn     = 64512
  environment = var.environment

  hub_vpc_id             = module.hub_vpc.vpc_id
  hub_subnet_ids         = module.hub_vpc.public_subnet_ids
  hub_route_table_ids    = module.hub_vpc.public_route_table_ids

  service_vpc_id          = module.service_vpc.vpc_id
  service_subnet_ids      = module.service_vpc.private_subnet_ids
  service_route_table_ids = concat(
    module.service_vpc.public_route_table_ids,
    module.service_vpc.private_route_table_ids,
    module.service_vpc.data_route_table_ids
  )

  management_vpc_id          = module.management_vpc.vpc_id
  management_subnet_ids      = module.management_vpc.private_subnet_ids
  management_route_table_ids = module.management_vpc.private_route_table_ids

  # Route isolation: Customer VPN routes never reach management VPC
  customer_vpn_configs = var.customer_vpn_configs

  tags = local.common_tags
}

# ── VPN (Site-to-Site + Client) ───────────────────────────────────────────────

module "vpn" {
  source = "./modules/vpn"

  environment = var.environment

  # Site-to-Site: VGW attached to Hub VPC
  hub_vpc_id              = module.hub_vpc.vpc_id
  hub_public_subnet_ids   = module.hub_vpc.public_subnet_ids
  hub_route_table_ids     = module.hub_vpc.public_route_table_ids
  transit_gateway_id      = module.transit_gateway.transit_gateway_id
  customer_vpn_configs    = var.customer_vpn_configs

  # Client VPN: ENIs in Service VPC (authorizes to app subnets)
  client_vpn_cidr              = var.client_vpn_cidr
  client_vpn_server_cert_arn   = var.client_vpn_server_cert_arn
  client_vpn_root_cert_arn     = var.client_vpn_root_cert_arn
  service_vpc_id               = module.service_vpc.vpc_id
  service_private_subnet_ids   = module.service_vpc.private_subnet_ids

  tags = local.common_tags
}

# ── PrivateLink + ALB/WAF ─────────────────────────────────────────────────────

module "privatelink" {
  source = "./modules/privatelink"

  environment = var.environment

  service_vpc_id              = module.service_vpc.vpc_id
  service_public_subnet_ids   = module.service_vpc.public_subnet_ids
  service_private_subnet_ids  = module.service_vpc.private_subnet_ids

  acm_certificate_arn   = var.acm_certificate_arn
  app_port              = var.app_port
  privatelink_customers = var.privatelink_customers

  # ALB SG injected from security module
  alb_security_group_id = module.security.alb_security_group_id
  app_security_group_id = module.security.app_security_group_id

  tags = local.common_tags
}

# ── Security (SGs, WAF, GuardDuty, Config) ───────────────────────────────────

module "security" {
  source = "./modules/security"

  environment = var.environment

  service_vpc_id       = module.service_vpc.vpc_id
  management_vpc_id    = module.management_vpc.vpc_id
  hub_vpc_id           = module.hub_vpc.vpc_id

  service_public_subnet_cidrs  = module.service_vpc.public_subnet_cidrs
  service_private_subnet_cidrs = module.service_vpc.private_subnet_cidrs
  service_data_subnet_cidrs    = module.service_vpc.data_subnet_cidrs
  management_private_subnet_cidrs = module.management_vpc.private_subnet_cidrs
  client_vpn_cidr              = var.client_vpn_cidr

  app_port = var.app_port

  # Monitoring
  hub_flow_log_group_name        = module.hub_vpc.flow_log_group_name
  service_flow_log_group_name    = module.service_vpc.flow_log_group_name
  management_flow_log_group_name = module.management_vpc.flow_log_group_name
  alarm_sns_email                = var.alarm_sns_email

  # Feature flags
  enable_guardduty  = var.enable_guardduty
  enable_aws_config = var.enable_aws_config

  tags = local.common_tags
}
