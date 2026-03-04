output "transit_gateway_id" {
  description = "ID of the Transit Gateway"
  value       = aws_ec2_transit_gateway.this.id
}

output "transit_gateway_arn" {
  description = "ARN of the Transit Gateway"
  value       = aws_ec2_transit_gateway.this.arn
}

output "service_route_table_id" {
  description = "TGW route table ID for Service VPC attachment"
  value       = aws_ec2_transit_gateway_route_table.service.id
}

output "management_route_table_id" {
  description = "TGW route table ID for Management VPC attachment"
  value       = aws_ec2_transit_gateway_route_table.management.id
}

output "vpn_route_table_id" {
  description = "TGW route table ID for VPN attachments (customer routes propagate here)"
  value       = aws_ec2_transit_gateway_route_table.vpn.id
}

output "hub_route_table_id" {
  description = "TGW route table ID for Hub VPC attachment"
  value       = aws_ec2_transit_gateway_route_table.hub.id
}

output "hub_attachment_id" {
  description = "TGW attachment ID for Hub VPC"
  value       = aws_ec2_transit_gateway_vpc_attachment.hub.id
}

output "service_attachment_id" {
  description = "TGW attachment ID for Service VPC"
  value       = aws_ec2_transit_gateway_vpc_attachment.service.id
}

output "management_attachment_id" {
  description = "TGW attachment ID for Management VPC"
  value       = aws_ec2_transit_gateway_vpc_attachment.management.id
}
