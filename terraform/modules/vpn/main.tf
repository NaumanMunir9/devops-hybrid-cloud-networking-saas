# ── Virtual Private Gateway (Site-to-Site VPN anchor on Hub VPC) ──────────────

resource "aws_vpn_gateway" "this" {
  vpc_id          = var.hub_vpc_id
  amazon_side_asn = 64512

  tags = merge(var.tags, { Name = "${var.environment}-vgw" })
}

resource "aws_vpn_gateway_route_propagation" "hub" {
  count          = length(var.hub_route_table_ids)
  vpn_gateway_id = aws_vpn_gateway.this.id
  route_table_id = var.hub_route_table_ids[count.index]
}

# ── Customer Gateways (one per enterprise/on-premises customer) ───────────────

resource "aws_customer_gateway" "this" {
  for_each = { for c in var.customer_vpn_configs : c.name => c }

  bgp_asn    = each.value.bgp_asn
  ip_address = each.value.public_ip
  type       = "ipsec.1"

  tags = merge(var.tags, { Name = "${var.environment}-cgw-${each.key}" })
}

# ── Site-to-Site VPN Connections (IKEv2, AES-256-GCM, BGP, active/active) ────

resource "aws_vpn_connection" "this" {
  for_each = aws_customer_gateway.this

  vpn_gateway_id      = aws_vpn_gateway.this.id
  customer_gateway_id = each.value.id
  type                = "ipsec.1"
  static_routes_only  = false  # BGP — dynamic routing, auto-failover between tunnels

  # Tunnel 1 — IKEv2, AES-256-GCM, DH group 14
  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256GCM16"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [14]
  tunnel1_phase2_encryption_algorithms = ["AES256GCM16"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [14]
  tunnel1_startup_action               = "start"   # Initiate IKE from our side

  # Tunnel 2 — same crypto profile, different AZ endpoint
  tunnel2_ike_versions                 = ["ikev2"]
  tunnel2_phase1_encryption_algorithms = ["AES256GCM16"]
  tunnel2_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase1_dh_group_numbers      = [14]
  tunnel2_phase2_encryption_algorithms = ["AES256GCM16"]
  tunnel2_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase2_dh_group_numbers      = [14]
  tunnel2_startup_action               = "start"

  tags = merge(var.tags, { Name = "${var.environment}-vpn-${each.key}" })
}

# ── CloudWatch Alarms: VPN Tunnel Down ────────────────────────────────────────

resource "aws_cloudwatch_metric_alarm" "vpn_tunnel_down" {
  for_each = aws_vpn_connection.this

  alarm_name          = "${var.environment}-vpn-${each.key}-tunnel-down"
  alarm_description   = "VPN tunnel down for customer ${each.key}"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "TunnelState"
  namespace           = "AWS/VPN"
  period              = 60
  statistic           = "Maximum"
  threshold           = 1
  treat_missing_data  = "breaching"

  dimensions = {
    VpnId = each.value.id
  }

  alarm_actions = var.alarm_sns_arn != "" ? [var.alarm_sns_arn] : []
  ok_actions    = var.alarm_sns_arn != "" ? [var.alarm_sns_arn] : []

  tags = var.tags
}

# ── Client VPN Endpoint (mutual TLS, admin/ops access — replaces bastion) ─────

resource "aws_ec2_client_vpn_endpoint" "this" {
  count = var.client_vpn_server_cert_arn != "" ? 1 : 0

  description            = "${var.environment} Client VPN — operator access, no bastion"
  server_certificate_arn = var.client_vpn_server_cert_arn
  client_cidr_block      = var.client_vpn_cidr    # 172.16.0.0/22 — non-overlapping

  split_tunnel = true   # Only tunnel VPC-bound traffic; internet stays local

  authentication_options {
    type                       = "certificate-authentication"
    root_certificate_chain_arn = var.client_vpn_root_cert_arn
  }

  connection_log_options {
    enabled               = true
    cloudwatch_log_group  = aws_cloudwatch_log_group.client_vpn[0].name
    cloudwatch_log_stream = aws_cloudwatch_log_stream.client_vpn[0].name
  }

  dns_servers = ["169.254.169.253"]  # AmazonProvidedDNS

  tags = merge(var.tags, { Name = "${var.environment}-client-vpn" })
}

resource "aws_cloudwatch_log_group" "client_vpn" {
  count             = var.client_vpn_server_cert_arn != "" ? 1 : 0
  name              = "/aws/client-vpn/${var.environment}"
  retention_in_days = 90

  tags = var.tags
}

resource "aws_cloudwatch_log_stream" "client_vpn" {
  count          = var.client_vpn_server_cert_arn != "" ? 1 : 0
  name           = "connections"
  log_group_name = aws_cloudwatch_log_group.client_vpn[0].name
}

# Associate Client VPN with Service VPC private subnets (operators reach app tier)
resource "aws_ec2_client_vpn_network_association" "service" {
  count = var.client_vpn_server_cert_arn != "" ? length(var.service_private_subnet_ids) : 0

  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this[0].id
  subnet_id              = var.service_private_subnet_ids[count.index]
}

# Authorization: allow all Client VPN users to reach Service VPC subnets
resource "aws_ec2_client_vpn_authorization_rule" "service_vpc" {
  count = var.client_vpn_server_cert_arn != "" ? 1 : 0

  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this[0].id
  target_network_cidr    = var.service_vpc_cidr
  authorize_all_groups   = true
  description            = "Allow all Client VPN users to reach Service VPC"
}

resource "aws_ec2_client_vpn_authorization_rule" "management_vpc" {
  count = var.client_vpn_server_cert_arn != "" ? 1 : 0

  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this[0].id
  target_network_cidr    = var.management_vpc_cidr
  authorize_all_groups   = true
  description            = "Allow all Client VPN users to reach Management VPC"
}
