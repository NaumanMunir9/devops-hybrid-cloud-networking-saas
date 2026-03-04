#!/usr/bin/env bash
# prerequisites.sh — Validate environment before deploying hybrid cloud networking stack
# Usage: ./scripts/prerequisites.sh
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
PASS="${GREEN}[PASS]${NC}"; FAIL="${RED}[FAIL]${NC}"; WARN="${YELLOW}[WARN]${NC}"

errors=0

check() {
  local label="$1"; shift
  if "$@" &>/dev/null; then
    echo -e "${PASS} ${label}"
  else
    echo -e "${FAIL} ${label}"
    ((errors++))
  fi
}

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo " Habanero Hybrid Cloud Networking — Prerequisites"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# ── Tool versions ──────────────────────────────────────────────────────────────

echo ""
echo "[ Tools ]"

check "AWS CLI v2 installed" aws --version

AWS_VERSION=$(aws --version 2>&1 | awk '{print $1}' | cut -d/ -f2 | cut -d. -f1)
if [[ "$AWS_VERSION" -ge 2 ]]; then
  echo -e "${PASS} AWS CLI v2 (found v${AWS_VERSION})"
else
  echo -e "${FAIL} AWS CLI v1 detected — v2 required"
  ((errors++))
fi

check "terraform installed" terraform version

TF_VERSION=$(terraform version -json 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin)['terraform_version'])" 2>/dev/null || echo "0.0.0")
TF_MAJOR=$(echo "$TF_VERSION" | cut -d. -f1)
TF_MINOR=$(echo "$TF_VERSION" | cut -d. -f2)
if [[ "$TF_MAJOR" -ge 1 && "$TF_MINOR" -ge 7 ]]; then
  echo -e "${PASS} Terraform >= 1.7 (found ${TF_VERSION})"
else
  echo -e "${FAIL} Terraform >= 1.7 required (found ${TF_VERSION})"
  ((errors++))
fi

check "jq installed"      jq --version
check "python3 installed" python3 --version

# ── AWS credentials ────────────────────────────────────────────────────────────

echo ""
echo "[ AWS Credentials ]"

check "AWS credentials configured" aws sts get-caller-identity

ACCOUNT=$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo "unknown")
REGION=$(aws configure get region 2>/dev/null || echo "not set")
echo -e "    Account: ${ACCOUNT}"
echo -e "    Region:  ${REGION}"

if [[ "$REGION" == "not set" ]]; then
  echo -e "${WARN} AWS region not set — set AWS_DEFAULT_REGION or run 'aws configure'"
fi

# ── Service quotas ────────────────────────────────────────────────────────────

echo ""
echo "[ Service Quotas ]"

TGW_COUNT=$(aws ec2 describe-transit-gateways \
  --query 'length(TransitGateways[?State==`available`])' \
  --output text 2>/dev/null || echo "error")

if [[ "$TGW_COUNT" == "error" ]]; then
  echo -e "${WARN} Could not query Transit Gateways (check IAM permissions)"
elif [[ "$TGW_COUNT" -ge 5 ]]; then
  echo -e "${WARN} ${TGW_COUNT}/5 Transit Gateways in use — request quota increase if needed"
else
  echo -e "${PASS} TGW quota OK (${TGW_COUNT}/5 in use)"
fi

VPN_COUNT=$(aws ec2 describe-vpn-connections \
  --filters "Name=state,Values=available,pending" \
  --query 'length(VpnConnections)' \
  --output text 2>/dev/null || echo "error")

if [[ "$VPN_COUNT" == "error" ]]; then
  echo -e "${WARN} Could not query VPN connections (check IAM permissions)"
elif [[ "$VPN_COUNT" -ge 40 ]]; then
  echo -e "${WARN} ${VPN_COUNT}/50 VPN connections in use — approaching default quota"
else
  echo -e "${PASS} VPN connection quota OK (${VPN_COUNT}/50 in use)"
fi

# ── tfvars file ───────────────────────────────────────────────────────────────

echo ""
echo "[ Configuration ]"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/../terraform"

if [[ -f "${TERRAFORM_DIR}/terraform.tfvars" ]]; then
  echo -e "${PASS} terraform.tfvars found"
else
  echo -e "${FAIL} terraform.tfvars not found"
  echo "       Run: cp ${TERRAFORM_DIR}/terraform.tfvars.example ${TERRAFORM_DIR}/terraform.tfvars"
  echo "       Then edit with your actual values."
  ((errors++))
fi

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [[ $errors -eq 0 ]]; then
  echo -e "${PASS} All checks passed. Ready to deploy."
  echo "   Next: ./scripts/deploy.sh"
else
  echo -e "${FAIL} ${errors} check(s) failed. Fix issues above before deploying."
  exit 1
fi
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
