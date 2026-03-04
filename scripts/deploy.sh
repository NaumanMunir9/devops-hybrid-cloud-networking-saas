#!/usr/bin/env bash
# deploy.sh — Bootstrap state backend and deploy hybrid cloud networking stack
# Usage: ./scripts/deploy.sh [--auto-approve]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/../terraform"
AUTO_APPROVE="${1:-}"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
log() { echo -e "${GREEN}[deploy]${NC} $*"; }
warn() { echo -e "${YELLOW}[warn]${NC} $*"; }

# ── Validate prerequisites ────────────────────────────────────────────────────

log "Running prerequisite checks..."
bash "${SCRIPT_DIR}/prerequisites.sh"

# ── Bootstrap S3 state backend (idempotent) ───────────────────────────────────

REGION=$(aws configure get region 2>/dev/null || echo "us-east-1")
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
STATE_BUCKET="${ACCOUNT}-habanero-tf-state-${REGION}"
LOCK_TABLE="terraform-state-lock"

log "Bootstrapping Terraform state backend..."

# Create S3 bucket if it doesn't exist
if ! aws s3 ls "s3://${STATE_BUCKET}" &>/dev/null; then
  log "Creating state bucket: ${STATE_BUCKET}"
  if [[ "$REGION" == "us-east-1" ]]; then
    aws s3api create-bucket --bucket "${STATE_BUCKET}" --region "${REGION}"
  else
    aws s3api create-bucket \
      --bucket "${STATE_BUCKET}" \
      --region "${REGION}" \
      --create-bucket-configuration LocationConstraint="${REGION}"
  fi
  aws s3api put-bucket-versioning \
    --bucket "${STATE_BUCKET}" \
    --versioning-configuration Status=Enabled
  aws s3api put-bucket-encryption \
    --bucket "${STATE_BUCKET}" \
    --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
  aws s3api put-public-access-block \
    --bucket "${STATE_BUCKET}" \
    --public-access-block-configuration \
    'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true'
else
  log "State bucket already exists: ${STATE_BUCKET}"
fi

# Create DynamoDB lock table if it doesn't exist
if ! aws dynamodb describe-table --table-name "${LOCK_TABLE}" --region "${REGION}" &>/dev/null; then
  log "Creating DynamoDB lock table: ${LOCK_TABLE}"
  aws dynamodb create-table \
    --table-name "${LOCK_TABLE}" \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --region "${REGION}"
  aws dynamodb wait table-exists --table-name "${LOCK_TABLE}" --region "${REGION}"
else
  log "DynamoDB lock table already exists: ${LOCK_TABLE}"
fi

# ── Update backend config in versions.tf ─────────────────────────────────────

log "Writing backend config..."
sed -i "s/REPLACE_WITH_STATE_BUCKET/${STATE_BUCKET}/g" "${TERRAFORM_DIR}/versions.tf" 2>/dev/null || true

# ── Terraform Init ────────────────────────────────────────────────────────────

log "terraform init..."
cd "${TERRAFORM_DIR}"
terraform init \
  -backend-config="bucket=${STATE_BUCKET}" \
  -backend-config="key=hybrid-cloud-networking/terraform.tfstate" \
  -backend-config="region=${REGION}" \
  -backend-config="encrypt=true" \
  -backend-config="dynamodb_table=${LOCK_TABLE}"

# ── Terraform Validate ────────────────────────────────────────────────────────

log "terraform validate..."
terraform validate

# ── Terraform Plan ────────────────────────────────────────────────────────────

log "terraform plan..."
terraform plan -out=tfplan

# ── Terraform Apply ───────────────────────────────────────────────────────────

if [[ "${AUTO_APPROVE}" == "--auto-approve" ]]; then
  warn "Auto-approving apply (--auto-approve flag set)"
  terraform apply -auto-approve tfplan
else
  echo ""
  echo "Review the plan above. Type 'yes' to apply or Ctrl+C to abort."
  terraform apply tfplan
fi

# ── Post-deploy summary ───────────────────────────────────────────────────────

log "Deployment complete. Key outputs:"
terraform output -json | python3 -c "
import sys, json
outputs = json.load(sys.stdin)
keys = ['transit_gateway_id','alb_dns_name','privatelink_service_name','client_vpn_endpoint_id','guardduty_detector_id']
for k in keys:
    if k in outputs:
        val = outputs[k].get('value', 'n/a')
        print(f'  {k}: {val}')
"

rm -f tfplan
log "Done."
