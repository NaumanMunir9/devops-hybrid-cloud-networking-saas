# ── Transit Gateway ───────────────────────────────────────────────────────────

resource "aws_ec2_transit_gateway" "this" {
  amazon_side_asn                 = var.bgp_asn
  auto_accept_shared_attachments  = "disable"   # Explicit acceptance required
  default_route_table_association = "disable"   # We manage route tables manually
  default_route_table_propagation = "disable"   # No automatic propagation — strict isolation
  dns_support                     = "enable"
  vpn_ecmp_support                = "enable"    # ECMP across dual active/active VPN tunnels

  description = "${var.name} - hub-and-spoke for hybrid cloud SaaS networking"

  tags = merge(var.tags, { Name = var.name, BGP_ASN = tostring(var.bgp_asn) })
}

# ── TGW Route Tables (one per attachment type = route isolation) ──────────────

resource "aws_ec2_transit_gateway_route_table" "service" {
  transit_gateway_id = aws_ec2_transit_gateway.this.id
  tags = merge(var.tags, { Name = "${var.name}-service-rt" })
}

resource "aws_ec2_transit_gateway_route_table" "management" {
  transit_gateway_id = aws_ec2_transit_gateway.this.id
  tags = merge(var.tags, { Name = "${var.name}-mgmt-rt" })
}

resource "aws_ec2_transit_gateway_route_table" "vpn" {
  transit_gateway_id = aws_ec2_transit_gateway.this.id
  # Customer VPN routes propagate to vpn-rt ONLY — never to management-rt
  tags = merge(var.tags, { Name = "${var.name}-vpn-rt" })
}

resource "aws_ec2_transit_gateway_route_table" "hub" {
  transit_gateway_id = aws_ec2_transit_gateway.this.id
  tags = merge(var.tags, { Name = "${var.name}-hub-rt" })
}

# ── VPC Attachments ───────────────────────────────────────────────────────────

resource "aws_ec2_transit_gateway_vpc_attachment" "hub" {
  transit_gateway_id                              = aws_ec2_transit_gateway.this.id
  vpc_id                                          = var.hub_vpc_id
  subnet_ids                                      = var.hub_subnet_ids
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  dns_support                                     = "enable"
  appliance_mode_support                          = "disable"

  tags = merge(var.tags, { Name = "${var.name}-hub-attach" })
}

resource "aws_ec2_transit_gateway_vpc_attachment" "service" {
  transit_gateway_id                              = aws_ec2_transit_gateway.this.id
  vpc_id                                          = var.service_vpc_id
  subnet_ids                                      = var.service_subnet_ids
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  dns_support                                     = "enable"
  appliance_mode_support                          = "disable"

  tags = merge(var.tags, { Name = "${var.name}-service-attach" })
}

resource "aws_ec2_transit_gateway_vpc_attachment" "management" {
  transit_gateway_id                              = aws_ec2_transit_gateway.this.id
  vpc_id                                          = var.management_vpc_id
  subnet_ids                                      = var.management_subnet_ids
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  dns_support                                     = "enable"
  appliance_mode_support                          = "disable"

  tags = merge(var.tags, { Name = "${var.name}-mgmt-attach" })
}

# ── Route Table Associations (each attachment → its RT) ───────────────────────

resource "aws_ec2_transit_gateway_route_table_association" "hub" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.hub.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

resource "aws_ec2_transit_gateway_route_table_association" "service" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.service.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.service.id
}

resource "aws_ec2_transit_gateway_route_table_association" "management" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.management.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.management.id
}

# ── Route Table Propagations ──────────────────────────────────────────────────
# Service VPC routes → Hub RT and VPN RT (customers can reach services)
# Hub VPC routes → Service RT and Management RT (ops can reach all)
# Management VPC routes → Management RT only
# Customer VPN routes → VPN RT only (NEVER to management-rt)

resource "aws_ec2_transit_gateway_route_table_propagation" "service_to_hub" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.service.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "service_to_vpn" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.service.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.vpn.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "hub_to_service" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.hub.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.service.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "hub_to_management" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.hub.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.management.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "management_to_hub" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.management.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

# ── Inject TGW routes into spoke VPC route tables ─────────────────────────────

# Hub VPC → route to Service VPC via TGW
resource "aws_route" "hub_to_service" {
  count                  = length(var.hub_route_table_ids)
  route_table_id         = var.hub_route_table_ids[count.index]
  destination_cidr_block = var.service_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.hub]
}

# Hub VPC → route to Management VPC via TGW
resource "aws_route" "hub_to_management" {
  count                  = length(var.hub_route_table_ids)
  route_table_id         = var.hub_route_table_ids[count.index]
  destination_cidr_block = var.management_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.hub]
}

# Service VPC → route to Hub VPC via TGW (for Client VPN users connecting to app tier)
resource "aws_route" "service_to_hub" {
  count                  = length(var.service_route_table_ids)
  route_table_id         = var.service_route_table_ids[count.index]
  destination_cidr_block = var.hub_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.service]
}

# Service VPC → route to Management VPC via TGW
resource "aws_route" "service_to_management" {
  count                  = length(var.service_route_table_ids)
  route_table_id         = var.service_route_table_ids[count.index]
  destination_cidr_block = var.management_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.service]
}

# Management VPC → route to Service VPC via TGW
resource "aws_route" "management_to_service" {
  count                  = length(var.management_route_table_ids)
  route_table_id         = var.management_route_table_ids[count.index]
  destination_cidr_block = var.service_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.management]
}

# Customer VPN routes: added dynamically when VPN connections propagate to vpn-rt
# These static blackhole entries prevent customers from reaching management VPC
resource "aws_ec2_transit_gateway_route" "block_customer_to_management" {
  destination_cidr_block         = var.management_vpc_cidr
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.vpn.id
  blackhole                      = true
}

# ── Resource Access Manager (share TGW with spoke accounts if needed) ─────────
# Uncomment to share TGW with additional AWS accounts
# resource "aws_ram_resource_share" "tgw" { ... }
