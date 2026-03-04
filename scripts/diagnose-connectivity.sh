#!/usr/bin/env bash
# diagnose-connectivity.sh — Diagnose VPN tunnels, BGP routes, PrivateLink health,
#                            Flow Logs delivery, and GuardDuty findings
# Usage: ./scripts/diagnose-connectivity.sh [--customer <name>]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/../terraform"
FILTER_CUSTOMER="${2:-}"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; CYAN='\033[0;36m'; NC='\033[0m'
section() { echo -e "\n${CYAN}━━━ $* ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"; }
ok()      { echo -e "${GREEN}  [OK]${NC} $*"; }
warn()    { echo -e "${YELLOW}  [WARN]${NC} $*"; }
fail()    { echo -e "${RED}  [FAIL]${NC} $*"; }

REGION=$(aws configure get region 2>/dev/null || echo "us-east-1")

# ── 1. VPN Tunnel Status ──────────────────────────────────────────────────────

section "Site-to-Site VPN Tunnel Status"

VPN_CONNECTIONS=$(aws ec2 describe-vpn-connections \
  --filters "Name=state,Values=available,pending" \
  --query 'VpnConnections[*].{ID:VpnConnectionId,CGW:CustomerGatewayId,T1:VgwTelemetry[0].Status,T1IP:VgwTelemetry[0].OutsideIpAddress,T1BGP:VgwTelemetry[0].AcceptedRouteCount,T2:VgwTelemetry[1].Status,T2IP:VgwTelemetry[1].OutsideIpAddress,T2BGP:VgwTelemetry[1].AcceptedRouteCount}' \
  --output json 2>/dev/null)

if [[ "$VPN_CONNECTIONS" == "[]" || -z "$VPN_CONNECTIONS" ]]; then
  warn "No VPN connections found in state 'available' or 'pending'"
else
  echo "$VPN_CONNECTIONS" | python3 -c "
import sys, json
conns = json.load(sys.stdin)
for c in conns:
    print(f\"\n  Connection: {c['ID']} | CGW: {c['CGW']}\")
    t1_status = c.get('T1', 'UNKNOWN')
    t2_status = c.get('T2', 'UNKNOWN')
    t1_icon = '✓' if t1_status == 'UP' else '✗'
    t2_icon = '✓' if t2_status == 'UP' else '✗'
    print(f\"    Tunnel 1: {t1_icon} {t1_status} | IP: {c.get('T1IP','?')} | BGP routes: {c.get('T1BGP','?')}\")
    print(f\"    Tunnel 2: {t2_icon} {t2_status} | IP: {c.get('T2IP','?')} | BGP routes: {c.get('T2BGP','?')}\")
    if t1_status != 'UP' and t2_status != 'UP':
        print('    [!] BOTH TUNNELS DOWN — customer has no connectivity')
    elif t1_status != 'UP' or t2_status != 'UP':
        print('    [!] ONE TUNNEL DOWN — active/active redundancy degraded')
    else:
        print('    Active/active OK')
"
fi

# ── 2. Transit Gateway Route Tables ──────────────────────────────────────────

section "Transit Gateway Routes"

TGW_IDS=$(aws ec2 describe-transit-gateways \
  --filters "Name=state,Values=available" \
  --query 'TransitGateways[*].TransitGatewayId' \
  --output text 2>/dev/null)

for TGW_ID in $TGW_IDS; do
  echo "  TGW: ${TGW_ID}"
  aws ec2 describe-transit-gateway-route-tables \
    --filters "Name=transit-gateway-id,Values=${TGW_ID}" \
    --query 'TransitGatewayRouteTables[*].{Name:Tags[?Key==`Name`]|[0].Value,ID:TransitGatewayRouteTableId,State:State}' \
    --output table 2>/dev/null || warn "Could not list TGW route tables"
done

# ── 3. PrivateLink Endpoint Service Health ────────────────────────────────────

section "PrivateLink Endpoint Service Health"

ENDPOINT_SERVICES=$(aws ec2 describe-vpc-endpoint-service-configurations \
  --query 'ServiceConfigurations[*].{ServiceID:ServiceId,ServiceName:ServiceName,State:ServiceState,AcceptanceRequired:AcceptanceRequired,NLBs:NetworkLoadBalancerArns}' \
  --output json 2>/dev/null)

if [[ "$ENDPOINT_SERVICES" == "[]" || -z "$ENDPOINT_SERVICES" ]]; then
  warn "No VPC Endpoint Service configurations found"
else
  echo "$ENDPOINT_SERVICES" | python3 -c "
import sys, json
services = json.load(sys.stdin)
for s in services:
    state = s['State']
    icon = '✓' if state == 'Available' else '✗'
    print(f\"  {icon} {s['ServiceName']}\")
    print(f\"     State: {state} | Acceptance Required: {s['AcceptanceRequired']}\")
    print(f\"     NLBs: {', '.join(s.get('NLBs', []))}\")
"
fi

# Pending endpoint connections (waiting for acceptance)
PENDING=$(aws ec2 describe-vpc-endpoint-connections \
  --filters "Name=vpc-endpoint-state,Values=pendingAcceptance" \
  --query 'VpcEndpointConnections[*].{EndpointID:VpcEndpointId,Owner:VpcEndpointOwner,State:VpcEndpointState}' \
  --output json 2>/dev/null)

PENDING_COUNT=$(echo "$PENDING" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null || echo 0)
if [[ "$PENDING_COUNT" -gt 0 ]]; then
  warn "${PENDING_COUNT} endpoint connection(s) pending acceptance — review and approve:"
  echo "$PENDING" | python3 -c "
import sys, json
for e in json.load(sys.stdin):
    print(f\"  Endpoint: {e['EndpointID']} | Owner: {e['Owner']}\")
"
else
  ok "No pending endpoint connection approvals"
fi

# ── 4. Client VPN Status ──────────────────────────────────────────────────────

section "Client VPN Endpoint Status"

CVE=$(aws ec2 describe-client-vpn-endpoints \
  --query 'ClientVpnEndpoints[*].{ID:ClientVpnEndpointId,State:Status.Code,CIDR:ClientCidrBlock,ActiveConns:AssociatedTargetNetworks}' \
  --output json 2>/dev/null)

if [[ "$CVE" == "[]" || -z "$CVE" ]]; then
  warn "No Client VPN endpoints found"
else
  echo "$CVE" | python3 -c "
import sys, json
for e in json.load(sys.stdin):
    state = e.get('State','unknown')
    icon = '✓' if state == 'available' else '✗'
    print(f\"  {icon} {e['ID']} | State: {state} | CIDR: {e.get('CIDR','?')}\")
"
fi

# ── 5. VPC Flow Logs Delivery ─────────────────────────────────────────────────

section "VPC Flow Log Delivery Status"

FLOW_LOGS=$(aws ec2 describe-flow-logs \
  --query 'FlowLogs[*].{ID:FlowLogId,VPC:ResourceId,Status:FlowLogStatus,Destination:LogDestination,LastError:DeliverLogsErrorMessage}' \
  --output json 2>/dev/null)

if [[ "$FLOW_LOGS" == "[]" || -z "$FLOW_LOGS" ]]; then
  warn "No Flow Logs configured"
else
  echo "$FLOW_LOGS" | python3 -c "
import sys, json
for f in json.load(sys.stdin):
    status = f.get('Status','UNKNOWN')
    icon = '✓' if status == 'ACTIVE' else '✗'
    err = f.get('LastError') or ''
    print(f\"  {icon} VPC {f['VPC']}: {status}\")
    if err:
        print(f\"     Last Error: {err}\")
"
fi

# ── 6. GuardDuty Active Findings ──────────────────────────────────────────────

section "GuardDuty Active Findings (last 24h)"

DETECTOR_ID=$(aws guardduty list-detectors --query 'DetectorIds[0]' --output text 2>/dev/null || echo "")

if [[ -z "$DETECTOR_ID" || "$DETECTOR_ID" == "None" ]]; then
  warn "GuardDuty not enabled in this account/region"
else
  ok "GuardDuty detector: ${DETECTOR_ID}"

  # Get HIGH/CRITICAL findings from last 24 hours
  FINDINGS=$(aws guardduty list-findings \
    --detector-id "${DETECTOR_ID}" \
    --finding-criteria '{
      "Criterion": {
        "severity": {"Gte": 7},
        "updatedAt": {"Gte": '"$(($(date +%s) - 86400))000"'}
      }
    }' \
    --query 'FindingIds' \
    --output json 2>/dev/null)

  COUNT=$(echo "$FINDINGS" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null || echo 0)

  if [[ "$COUNT" -gt 0 ]]; then
    warn "${COUNT} HIGH/CRITICAL GuardDuty finding(s) in the last 24h"
    echo "  Run: aws guardduty get-findings --detector-id ${DETECTOR_ID} --finding-ids <IDs>"
  else
    ok "No HIGH/CRITICAL GuardDuty findings in the last 24h"
  fi
fi

# ── Summary ───────────────────────────────────────────────────────────────────

section "Diagnosis Complete"
echo "  Run with --customer <name> to focus on a specific customer connection."
echo "  For WAF analysis: aws wafv2 get-sampled-requests --scope REGIONAL --limit 100 ..."
echo "  For Flow Logs:    aws logs start-query --log-group-name /aws/vpc/flow-logs/..."
