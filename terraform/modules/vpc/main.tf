locals {
  name = var.name

  # Determine which subnet tiers exist
  has_public  = length(var.public_subnet_cidrs) > 0
  has_private = length(var.private_subnet_cidrs) > 0
  has_data    = length(var.data_subnet_cidrs) > 0
}

# ── VPC ───────────────────────────────────────────────────────────────────────

resource "aws_vpc" "this" {
  cidr_block           = var.cidr_block
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, { Name = local.name, VpcType = var.vpc_type })
}

# ── Subnets ───────────────────────────────────────────────────────────────────

resource "aws_subnet" "public" {
  count             = length(var.public_subnet_cidrs)
  vpc_id            = aws_vpc.this.id
  cidr_block        = var.public_subnet_cidrs[count.index]
  availability_zone = var.azs[count.index]

  map_public_ip_on_launch = false  # No auto-assign; ALB/NAT explicitly configured

  tags = merge(var.tags, {
    Name   = "${local.name}-public-${var.azs[count.index]}"
    Tier   = "public"
    "kubernetes.io/role/elb" = "1"  # Future-proof for ELB subnet discovery
  })
}

resource "aws_subnet" "private" {
  count             = length(var.private_subnet_cidrs)
  vpc_id            = aws_vpc.this.id
  cidr_block        = var.private_subnet_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = merge(var.tags, {
    Name = "${local.name}-private-${var.azs[count.index]}"
    Tier = "app"
  })
}

resource "aws_subnet" "data" {
  count             = length(var.data_subnet_cidrs)
  vpc_id            = aws_vpc.this.id
  cidr_block        = var.data_subnet_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = merge(var.tags, {
    Name = "${local.name}-data-${var.azs[count.index]}"
    Tier = "data"
  })
}

# ── Internet Gateway ──────────────────────────────────────────────────────────

resource "aws_internet_gateway" "this" {
  count  = local.has_public ? 1 : 0
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${local.name}-igw" })
}

# ── NAT Gateways (one per AZ for HA) ─────────────────────────────────────────

resource "aws_eip" "nat" {
  count  = var.enable_nat_gateway ? length(var.public_subnet_cidrs) : 0
  domain = "vpc"

  tags = merge(var.tags, { Name = "${local.name}-nat-eip-${count.index}" })
}

resource "aws_nat_gateway" "this" {
  count         = var.enable_nat_gateway ? length(var.public_subnet_cidrs) : 0
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  depends_on = [aws_internet_gateway.this]

  tags = merge(var.tags, { Name = "${local.name}-nat-${var.azs[count.index]}" })
}

# ── Route Tables ──────────────────────────────────────────────────────────────

resource "aws_route_table" "public" {
  count  = local.has_public ? 1 : 0
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this[0].id
  }

  tags = merge(var.tags, { Name = "${local.name}-public-rt" })
}

resource "aws_route_table" "private" {
  count  = var.enable_nat_gateway ? length(var.private_subnet_cidrs) : (local.has_private ? 1 : 0)
  vpc_id = aws_vpc.this.id

  dynamic "route" {
    for_each = var.enable_nat_gateway ? [count.index] : []
    content {
      cidr_block     = "0.0.0.0/0"
      nat_gateway_id = aws_nat_gateway.this[route.value].id
    }
  }

  tags = merge(var.tags, {
    Name = var.enable_nat_gateway ? "${local.name}-private-rt-${count.index}" : "${local.name}-private-rt"
  })
}

resource "aws_route_table" "data" {
  count  = local.has_data ? 1 : 0
  vpc_id = aws_vpc.this.id
  # Data subnets: no internet route — only TGW (added by transit-gateway module)

  tags = merge(var.tags, { Name = "${local.name}-data-rt" })
}

# ── Route Table Associations ──────────────────────────────────────────────────

resource "aws_route_table_association" "public" {
  count          = length(var.public_subnet_cidrs)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public[0].id
}

resource "aws_route_table_association" "private" {
  count     = length(var.private_subnet_cidrs)
  subnet_id = aws_subnet.private[count.index].id
  # If per-AZ NAT GW, use matching RT; otherwise use the single RT
  route_table_id = var.enable_nat_gateway ? aws_route_table.private[count.index].id : aws_route_table.private[0].id
}

resource "aws_route_table_association" "data" {
  count          = length(var.data_subnet_cidrs)
  subnet_id      = aws_subnet.data[count.index].id
  route_table_id = aws_route_table.data[0].id
}

# ── NACLs ─────────────────────────────────────────────────────────────────────
# NACLs are stateless — both inbound AND outbound rules required
# Ephemeral ports 1024-65535 must be open outbound for established connections

resource "aws_network_acl" "public" {
  count  = local.has_public ? 1 : 0
  vpc_id = aws_vpc.this.id
  subnet_ids = aws_subnet.public[*].id

  # Inbound
  ingress { rule_no = 100; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 443; to_port = 443 }
  ingress { rule_no = 110; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 80; to_port = 80 }
  ingress { rule_no = 900; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 1024; to_port = 65535 }

  # Outbound
  egress { rule_no = 100; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 443; to_port = 443 }
  egress { rule_no = 110; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 80; to_port = 80 }
  egress { rule_no = 900; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 1024; to_port = 65535 }

  tags = merge(var.tags, { Name = "${local.name}-public-nacl" })
}

resource "aws_network_acl" "private" {
  count  = local.has_private ? 1 : 0
  vpc_id = aws_vpc.this.id
  subnet_ids = aws_subnet.private[*].id

  # Allow from public subnets (ALB → app tier)
  ingress { rule_no = 100; protocol = "tcp"; action = "allow"; cidr_block = var.cidr_block; from_port = 0; to_port = 65535 }
  # Allow TGW traffic (VPN customers → app)
  ingress { rule_no = 110; protocol = "tcp"; action = "allow"; cidr_block = "10.0.0.0/8"; from_port = 0; to_port = 65535 }
  ingress { rule_no = 120; protocol = "tcp"; action = "allow"; cidr_block = "172.16.0.0/12"; from_port = 0; to_port = 65535 }

  # Outbound: allow all within RFC1918 + ephemeral to internet (for NAT)
  egress { rule_no = 100; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 1024; to_port = 65535 }
  egress { rule_no = 110; protocol = "tcp"; action = "allow"; cidr_block = "0.0.0.0/0"; from_port = 443; to_port = 443 }

  tags = merge(var.tags, { Name = "${local.name}-private-nacl" })
}

resource "aws_network_acl" "data" {
  count  = local.has_data ? 1 : 0
  vpc_id = aws_vpc.this.id
  subnet_ids = aws_subnet.data[*].id

  # Data tier: ONLY accept traffic from private (app) subnets — hard deny everything else
  dynamic "ingress" {
    for_each = var.private_subnet_cidrs
    content {
      rule_no    = 100 + ingress.key
      protocol   = "tcp"
      action     = "allow"
      cidr_block = ingress.value
      from_port  = 0
      to_port    = 65535
    }
  }

  egress { rule_no = 100; protocol = "tcp"; action = "allow"; cidr_block = var.cidr_block; from_port = 1024; to_port = 65535 }

  tags = merge(var.tags, { Name = "${local.name}-data-nacl" })
}

# ── VPC Endpoints ─────────────────────────────────────────────────────────────

# S3 Gateway Endpoint — free, no NAT data-transfer charges
resource "aws_vpc_endpoint" "s3" {
  count           = var.enable_s3_gateway_endpoint ? 1 : 0
  vpc_id          = aws_vpc.this.id
  service_name    = "com.amazonaws.${data.aws_region.current.name}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    aws_route_table.private[*].id,
    aws_route_table.data[*].id
  )

  tags = merge(var.tags, { Name = "${local.name}-s3-endpoint" })
}

# SSM Interface Endpoints — required for Session Manager (no bastion)
resource "aws_vpc_endpoint" "ssm" {
  count               = var.enable_ssm_endpoints ? 1 : 0
  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.ssm"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.has_private ? aws_subnet.private[*].id : aws_subnet.public[*].id
  security_group_ids  = [aws_security_group.endpoints[0].id]

  tags = merge(var.tags, { Name = "${local.name}-ssm-endpoint" })
}

resource "aws_vpc_endpoint" "ssmmessages" {
  count               = var.enable_ssm_endpoints ? 1 : 0
  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.ssmmessages"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.has_private ? aws_subnet.private[*].id : aws_subnet.public[*].id
  security_group_ids  = [aws_security_group.endpoints[0].id]

  tags = merge(var.tags, { Name = "${local.name}-ssmmessages-endpoint" })
}

resource "aws_vpc_endpoint" "ec2messages" {
  count               = var.enable_ssm_endpoints ? 1 : 0
  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.ec2messages"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.has_private ? aws_subnet.private[*].id : aws_subnet.public[*].id
  security_group_ids  = [aws_security_group.endpoints[0].id]

  tags = merge(var.tags, { Name = "${local.name}-ec2messages-endpoint" })
}

# Secrets Manager Interface Endpoint
resource "aws_vpc_endpoint" "secretsmanager" {
  count               = var.enable_secretsmanager_endpoint ? 1 : 0
  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.endpoints[0].id]

  tags = merge(var.tags, { Name = "${local.name}-secretsmanager-endpoint" })
}

# SG for Interface Endpoints — allow HTTPS from within the VPC
resource "aws_security_group" "endpoints" {
  count       = (var.enable_ssm_endpoints || var.enable_secretsmanager_endpoint) ? 1 : 0
  name        = "${local.name}-endpoints-sg"
  description = "Allow HTTPS from VPC CIDR to Interface Endpoints"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "HTTPS from VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.cidr_block]
  }

  tags = merge(var.tags, { Name = "${local.name}-endpoints-sg" })
}

# ── VPC Flow Logs ─────────────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "flow_logs" {
  count             = var.enable_flow_logs ? 1 : 0
  name              = "/aws/vpc/flow-logs/${local.name}"
  retention_in_days = var.flow_log_retention_days

  tags = var.tags
}

resource "aws_iam_role" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0
  name  = "${local.name}-vpc-flow-logs-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "vpc-flow-logs.amazonaws.com" }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0
  name  = "${local.name}-vpc-flow-logs-policy"
  role  = aws_iam_role.flow_logs[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogGroup",
        "logs:CreateLogStream",
        "logs:PutLogEvents",
        "logs:DescribeLogGroups",
        "logs:DescribeLogStreams"
      ]
      Resource = "*"
    }]
  })
}

resource "aws_flow_log" "this" {
  count           = var.enable_flow_logs ? 1 : 0
  iam_role_arn    = aws_iam_role.flow_logs[0].arn
  log_destination = aws_cloudwatch_log_group.flow_logs[0].arn
  traffic_type    = "ALL"  # Capture ACCEPT and REJECT for full visibility
  vpc_id          = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${local.name}-flow-log" })
}

data "aws_region" "current" {}
