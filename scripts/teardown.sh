#!/usr/bin/env bash
# teardown.sh — Safely destroy the hybrid cloud networking stack
# Safe drain order: VPN connections → PrivateLink endpoints → full destroy
# Usage: ./scripts/teardown.sh [--auto-approve]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/../terraform"
AUTO_APPROVE="${1:-}"

RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'; NC='\033[0m'
log()  { echo -e "${GREEN}[teardown]${NC} $*"; }
warn() { echo -e "${YELLOW}[warn]${NC} $*"; }
err()  { echo -e "${RED}[error]${NC} $*"; }

# ── Safety gate ───────────────────────────────────────────────────────────────

if [[ "${AUTO_APPROVE}" != "--auto-approve" ]]; then
  echo ""
  warn "This will DESTROY all networking resources including:"
  warn "  - Transit Gateway and all VPC attachments"
  warn "  - All Site-to-Site VPN connections"
  warn "  - Client VPN endpoint"
  warn "  - PrivateLink Endpoint Service (all customer endpoints will break)"
  warn "  - ALB, NLB, WAF, Security Groups"
  warn "  - VPC Flow Logs and CloudWatch alarms"
  echo ""
  read -rp "Type DESTROY to confirm: " confirm
  if [[ "$confirm" != "DESTROY" ]]; then
    log "Teardown aborted."
    exit 0
  fi
fi

# ── Step 1: Notify customers (informational) ──────────────────────────────────

log "Step 1: Listing active VPN connections before teardown..."
aws ec2 describe-vpn-connections \
  --filters "Name=state,Values=available,pending" \
  --query 'VpnConnections[*].{ID:VpnConnectionId,Customer:CustomerGatewayId,State:State}' \
  --output table 2>/dev/null || warn "Could not list VPN connections (check permissions)"

log "Step 2: Listing active PrivateLink endpoint connections..."
# Get endpoint service IDs from Terraform state
ENDPOINT_SERVICE_ID=$(cd "${TERRAFORM_DIR}" && terraform output -raw endpoint_service_id 2>/dev/null || echo "")
if [[ -n "$ENDPOINT_SERVICE_ID" ]]; then
  aws ec2 describe-vpc-endpoint-connections \
    --filters "Name=vpc-endpoint-service-id,Values=${ENDPOINT_SERVICE_ID}" \
    --query 'VpcEndpointConnections[*].{EndpointID:VpcEndpointId,State:VpcEndpointState,Owner:VpcEndpointOwner}' \
    --output table 2>/dev/null || warn "Could not query endpoint connections"
fi

# ── Step 3: Terraform destroy ─────────────────────────────────────────────────

cd "${TERRAFORM_DIR}"

log "Step 3: terraform init (ensure backend configured)..."
terraform init -reconfigure &>/dev/null || terraform init

log "Step 4: terraform destroy..."
if [[ "${AUTO_APPROVE}" == "--auto-approve" ]]; then
  terraform destroy -auto-approve
else
  terraform destroy
fi

log "All infrastructure destroyed."
warn "Remember to:"
warn "  1. Notify customers their VPN tunnels / PrivateLink endpoints are removed"
warn "  2. Update DNS records if ALB alias records existed"
warn "  3. Archive tfstate backup from S3 before deleting state bucket"
