# Hybrid Cloud Networking — Managed SaaS Platform

> Production-grade AWS network architecture for a managed data protection SaaS: multi-VPC isolation, customer connectivity via PrivateLink and Site-to-Site VPN, zero trust security groups, and automated TLS management.

## Problem Statement

Managed SaaS platforms serving enterprise data protection customers face a fundamental networking tension: customers need direct, low-latency access to the service without exposing it to the public internet, while the platform must operate across hybrid cloud boundaries with overlapping CIDR ranges from dozens of customer environments. Standard VPC peering breaks at scale (no transitive routing), shared TLS endpoints leak cross-tenant traffic, and most "hybrid connectivity" guides stop at the cloud boundary — leaving the critical path from customer data center to cloud service underdocumented and fragile.

## Solution Overview

This repository implements a hub-and-spoke network architecture with three isolation tiers: a service VPC (data plane), a management VPC (control plane), and a dedicated connectivity hub (Transit Gateway) for customer on-premises connections. Customer connectivity is served via AWS PrivateLink (zero-trust, no route exposure) for cloud-to-cloud connections, and AWS Site-to-Site VPN for on-premises data centers. All service endpoints are NLB-backed PrivateLink services with per-customer security group isolation. Zero trust is enforced at every hop: NACLs at subnet boundaries, tiered security groups (no `0.0.0.0/0` ingress except WAF-fronted ALB), and VPC Flow Logs shipped to CloudWatch for automated anomaly alerting.

## Architecture

```mermaid
flowchart TB
    subgraph Internet["🌐 Internet"]
        EndUser["👤 Admin / Ops\n(Client VPN + MFA)"]
        PublicDNS["🌍 Route53 Public\n(*.habanero.io)"]
    end

    subgraph CustomerA["🏢 Customer A — On-Premises"]
        DC_A["Data Center\n(10.100.0.0/16)"]
        CGW_A["Customer Gateway\n(BGP or static)"]
    end

    subgraph CustomerB["🏢 Customer B — AWS VPC"]
        VPC_B["Customer VPC\n(10.200.0.0/16)"]
        VPC_Endpoint["🔗 VPC Endpoint\n(Interface, PrivateLink)"]
    end

    subgraph AWS["☁️ AWS — us-east-1"]
        subgraph HubVPC["🔀 Connectivity Hub VPC (10.0.0.0/16)"]
            TGW["⚡ Transit Gateway\n(BGP, route tables)"]
            VPNG_A["🔒 VPN Gateway A\nSite-to-Site VPN\n(IKEv2, AES-256)"]
            ClientVPN["🔑 AWS Client VPN\n(mutual TLS + AD auth)\nOps access only"]
        end

        subgraph ServiceVPC["⚙️ Service VPC (10.1.0.0/16)"]
            subgraph PublicTier["🌐 Public Tier"]
                WAF["🛡️ AWS WAF\n(OWASP managed rules)"]
                ALB["⚖️ ALB\n(TLS 1.3, ACM cert)\nAdmin UI / API"]
            end
            subgraph PrivateTier["🔒 Private Tier (App)"]
                NLB["⚖️ NLB\n(TCP 443)\nPrivateLink Endpoint Service"]
                AppSG["📦 Application Tier\n(SG: NLB ingress only)\nHabanero Services"]
            end
            subgraph DataTier["🗂️ Data Tier"]
                DataSG["🗄️ Data / Storage Tier\n(SG: App tier ingress only)"]
                VPCEndpointS3["🔗 S3 Gateway Endpoint\n(no NAT needed)"]
            end
        end

        subgraph MgmtVPC["🔧 Management VPC (10.2.0.0/16)"]
            Bastion["🔒 SSM Session Manager\n(no bastion, no SSH)"]
            Monitoring["📊 CloudWatch + Flow Logs\nVPC Reachability Analyzer"]
        end

        subgraph DNS["🔍 Private DNS"]
            R53Private["Route53 Private Zone\n(habanero.internal)\nAssociated to all VPCs"]
        end

        TGW <--> ServiceVPC
        TGW <--> MgmtVPC
        TGW <--> VPNG_A
    end

    CGW_A -->|"IKEv2 IPsec tunnel\nBGP AS 65000"| VPNG_A
    VPC_Endpoint -->|"AWS backbone\n(no public internet)"| NLB
    EndUser -->|"mTLS + AD"| ClientVPN
    ClientVPN --> TGW
    PublicDNS --> WAF
    WAF --> ALB
    ALB --> AppSG
    NLB --> AppSG
    AppSG --> DataSG
    DataSG --> VPCEndpointS3
```

## Tech Stack

| Layer | Technology |
|---|---|
| Cloud | AWS (us-east-1 multi-AZ) |
| IaC | Terraform ≥ 1.7 |
| Connectivity Hub | AWS Transit Gateway (BGP, route tables) |
| Customer VPN | AWS Site-to-Site VPN (IKEv2, AES-256-GCM, BGP) |
| SaaS Exposure | AWS PrivateLink (NLB-backed Endpoint Service) |
| Ops Access | AWS Client VPN (mTLS + AWS Directory Service) |
| Load Balancers | ALB (HTTPS, WAF-fronted) + NLB (TCP, PrivateLink) |
| TLS | ACM (auto-renewed), TLS 1.2 minimum, 1.3 preferred |
| DNS | Route53 (public + private hosted zones) |
| Security | AWS WAF, Security Groups, NACLs, GuardDuty, AWS Config |
| Monitoring | VPC Flow Logs → CloudWatch Logs → Metric Filters + Alarms |
| Remote Access | AWS Systems Manager Session Manager (no SSH/bastion) |
| State Backend | S3 + DynamoDB (encrypted, versioned) |

## Prerequisites

- [ ] `aws-cli` v2 installed and configured (`aws configure`)
- [ ] `terraform` ≥ 1.7.0 installed (`brew install terraform` or tfenv)
- [ ] `jq` installed (`brew install jq`)
- [ ] AWS account with VPC, EC2, Route53, ACM, TGW permissions
- [ ] S3 bucket + DynamoDB table for Terraform state (see bootstrap script)
- [ ] ACM certificate for your domain (`*.habanero-example.io`) in us-east-1
- [ ] (For Client VPN) AWS Directory Service or certificates ready

## Quick Start

```bash
# Clone and enter repo
git clone https://github.com/NaumanMunir9/devops-hybrid-cloud-networking-saas.git
cd devops-hybrid-cloud-networking-saas

# Check prerequisites
./scripts/prerequisites.sh

# Initialize Terraform state backend (first time only)
./scripts/bootstrap-state.sh

# Configure your environment
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
# Edit terraform/terraform.tfvars with your values

# Deploy
cd terraform/
terraform init
terraform plan -out=tfplan
terraform apply tfplan

# Test connectivity
./scripts/diagnose-connectivity.sh
```

## Detailed Deployment Steps

### Step 1 — Bootstrap Terraform State Backend

Creates S3 bucket + DynamoDB lock table if they don't already exist.

```bash
export TF_STATE_BUCKET="habanero-tfstate-$(aws sts get-caller-identity --query Account --output text)"
export TF_STATE_REGION="us-east-1"

aws s3api create-bucket \
  --bucket "$TF_STATE_BUCKET" \
  --region "$TF_STATE_REGION"

aws s3api put-bucket-versioning \
  --bucket "$TF_STATE_BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-bucket-encryption \
  --bucket "$TF_STATE_BUCKET" \
  --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws dynamodb create-table \
  --table-name terraform-state-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region "$TF_STATE_REGION"
```

### Step 2 — Configure Variables

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Key values to set:
- `aws_region` — target region (default: `us-east-1`)
- `service_vpc_cidr` — Service VPC CIDR (avoid overlapping with customers)
- `management_vpc_cidr` — Management VPC CIDR
- `acm_certificate_arn` — ACM cert ARN for ALB HTTPS listener
- `customer_vpn_configs` — List of customer on-premises VPN configs

### Step 3 — Deploy Core Network (Transit Gateway + VPCs)

```bash
cd terraform/
terraform init -upgrade
terraform apply -target=module.hub_vpc -target=module.service_vpc -target=module.management_vpc
terraform apply -target=module.transit_gateway
```

> Deploy VPCs first, then TGW. This ordering avoids circular dependency on subnet IDs.

### Step 4 — Deploy Customer Connectivity

```bash
# Site-to-Site VPN for on-premises customers
terraform apply -target=module.site_to_site_vpn

# PrivateLink Endpoint Service for AWS-native customers
terraform apply -target=module.privatelink

# Verify VPN tunnel status
aws ec2 describe-vpn-connections \
  --filters "Name=state,Values=available" \
  --query 'VpnConnections[*].{ID:VpnConnectionId,State:State,Tunnels:VgwTelemetry}' \
  --output table
```

### Step 5 — Deploy Client VPN (Ops Access)

```bash
terraform apply -target=module.client_vpn

# Download client config
aws ec2 export-client-vpn-client-configuration \
  --client-vpn-endpoint-id $(terraform output -raw client_vpn_endpoint_id) \
  --output text > client-vpn.ovpn
```

### Step 6 — Deploy ALB + WAF + TLS

```bash
terraform apply -target=module.alb_waf
```

Verify TLS configuration:
```bash
ENDPOINT=$(terraform output -raw alb_dns_name)
curl -v "https://${ENDPOINT}/health" 2>&1 | grep -E "SSL|TLS|certificate"
```

### Step 7 — Enable Monitoring + Flow Logs

```bash
terraform apply
# Full apply — all remaining resources including Flow Logs, GuardDuty, Config

# Verify flow logs are active
aws ec2 describe-flow-logs \
  --query 'FlowLogs[*].{VPC:ResourceId,State:FlowLogStatus,Dest:LogDestination}' \
  --output table
```

## Configuration Reference

| Variable | Description | Default | Required |
|---|---|---|---|
| `aws_region` | AWS region | `us-east-1` | Yes |
| `environment` | Environment tag | `production` | Yes |
| `service_vpc_cidr` | Service VPC CIDR (data plane) | `10.1.0.0/16` | Yes |
| `management_vpc_cidr` | Management VPC CIDR (control plane) | `10.2.0.0/16` | Yes |
| `hub_vpc_cidr` | Transit hub VPC CIDR | `10.0.0.0/16` | Yes |
| `acm_certificate_arn` | ACM cert ARN for ALB | — | Yes |
| `customer_vpn_configs` | List of {name, bgp_asn, public_ip} objects | `[]` | No |
| `enable_guardduty` | Enable GuardDuty + VPC findings | `true` | No |
| `enable_aws_config` | Enable AWS Config for network compliance | `true` | No |
| `vpc_flow_log_retention_days` | CloudWatch Flow Log retention | `90` | No |
| `client_vpn_cidr` | Client VPN pool CIDR (must not overlap VPCs) | `172.16.0.0/22` | No |

## Architecture Decisions

- **Transit Gateway over VPC Peering:** TGW supports transitive routing and BGP, enabling hub-and-spoke connectivity to 100s of customer VPNs without peering mesh explosion. VPC peering is non-transitive — a chain of 3 VPCs requires 3 separate peerings.
- **PrivateLink over VPC Peering for customers:** PrivateLink exposes a single NLB endpoint per customer. No route table changes, no CIDR overlap problems, no lateral movement between tenants — services are not "in" the same network.
- **NLB for PrivateLink, ALB for public/admin:** PrivateLink requires an NLB (Layer 4). ALB handles admin/API traffic with WAF, Layer 7 routing, and Host/Path header inspection.
- **No SSH/bastion — SSM Session Manager only:** Bastion hosts require SG rules, key rotation, and audit trails per-key. SSM Session Manager provides audited shell access over HTTPS with IAM auth — no inbound port 22 anywhere.
- **NACLs + Security Groups in tiered layers:** SGs are stateful (connection-based), NACLs are stateless (packet-based). Using both creates defense-in-depth: NACLs block subnet-to-subnet traffic; SGs enforce per-resource allow-lists.

## Cost Estimate (Approximate)

| Resource | Monthly Cost |
|---|---|
| Transit Gateway (attachment × 3) | ~$109 |
| Site-to-Site VPN (2 tunnels) | ~$73 |
| AWS Client VPN (50 active hrs/day) | ~$110 |
| NLB (PrivateLink, 1 per customer) | ~$16 per customer |
| ALB (with WAF) | ~$25 + $6 WAF |
| VPC Flow Logs (CloudWatch ingestion) | ~$15 |
| GuardDuty (VPC flow analysis) | ~$4/GB analyzed |
| **Total (baseline, 3 customers)** | **~$400–500/month** |

## Cleanup

```bash
cd terraform/
terraform destroy -auto-approve

# Remove state bucket (WARNING: irreversible)
# aws s3 rb s3://${TF_STATE_BUCKET} --force
```

## Author

**Nauman Munir** — Senior DevOps & Cloud Engineer
- 🔗 [LinkedIn](https://www.linkedin.com/in/nauman-munir/)
- 💼 [Upwork](https://www.upwork.com/freelancers/~01bcb291153fc784dd?mp_source=share)
- 🐙 [GitHub](https://github.com/NaumanMunir9)

---
*Available for DevOps and Cloud Engineering engagements. Open to discussing your infrastructure challenges.*
