output "vpn_gateway_id" {
  description = "ID of the Virtual Private Gateway"
  value       = aws_vpn_gateway.this.id
}

output "customer_gateway_ids" {
  description = "Map of customer name → Customer Gateway ID"
  value       = { for k, v in aws_customer_gateway.this : k => v.id }
}

output "vpn_connection_ids" {
  description = "Map of customer name → VPN Connection ID"
  value       = { for k, v in aws_vpn_connection.this : k => v.id }
}

output "vpn_connection_tunnel1_addresses" {
  description = "Map of customer name → Tunnel 1 AWS outside IP (share with customer for CGW config)"
  value       = { for k, v in aws_vpn_connection.this : k => v.tunnel1_address }
  sensitive   = true
}

output "vpn_connection_tunnel2_addresses" {
  description = "Map of customer name → Tunnel 2 AWS outside IP"
  value       = { for k, v in aws_vpn_connection.this : k => v.tunnel2_address }
  sensitive   = true
}

output "vpn_connection_tunnel1_bgp_asns" {
  description = "Map of customer name → Tunnel 1 BGP ASN (AWS side)"
  value       = { for k, v in aws_vpn_connection.this : k => v.tunnel1_bgp_asn }
}

output "client_vpn_endpoint_id" {
  description = "Client VPN Endpoint ID"
  value       = length(aws_ec2_client_vpn_endpoint.this) > 0 ? aws_ec2_client_vpn_endpoint.this[0].id : null
}

output "client_vpn_dns_name" {
  description = "Client VPN DNS name (use in .ovpn profile)"
  value       = length(aws_ec2_client_vpn_endpoint.this) > 0 ? aws_ec2_client_vpn_endpoint.this[0].dns_name : null
}
