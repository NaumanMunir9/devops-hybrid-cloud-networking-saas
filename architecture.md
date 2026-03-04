# Architecture Diagrams — Hybrid Cloud SaaS Networking

---

## 1. Full Network Architecture

```mermaid
flowchart TB
    subgraph External["🌐 External Access Paths"]
        AdminUser["👤 Ops Engineer\n(AWS Client VPN\nmTLS + AD auth)"]
        CustomerOnPrem["🏢 Customer On-Premises\n(Site-to-Site VPN\nIKEv2 / BGP)"]
        CustomerAWS["☁️ Customer AWS VPC\n(PrivateLink Interface Endpoint)"]
        PublicAdmin["🌍 Admin Browser\n(HTTPS → ALB via WAF)"]
    end

    subgraph AWS_Network["☁️ AWS — us-east-1"]
        subgraph HubVPC["🔀 Hub VPC — 10.0.0.0/16\n(Transit connectivity only)"]
            TGW["⚡ Transit Gateway\nBGP AS 64512\nRoute tables: service / mgmt / vpn"]
            VGW["🔒 Virtual Private Gateway (VGW)\nSite-to-Site VPN termination\n2 tunnels — active/active IKEv2"]
            ClientVPN["🔑 AWS Client VPN Endpoint\n172.16.0.0/22 pool\nmTLS + AWS Managed AD"]
        end

        subgraph ServiceVPC["⚙️ Service VPC — 10.1.0.0/16"]
            subgraph PublicSubnets["🌐 Public Subnets (10.1.0.0/24, 10.1.1.0/24)"]
                WAF["🛡️ AWS WAF v2\n(OWASP CRS + rate limit)"]
                ALB_pub["⚖️ Application Load Balancer\nHTTPS:443 — ACM TLS 1.3\nAdmin UI + API"]
                NAT["🔀 NAT Gateway\n(outbound only)"]
            end
            subgraph AppSubnets["🔒 Private App Subnets (10.1.10.0/24, 10.1.11.0/24)"]
                NLB_pl["⚖️ Network Load Balancer\nTCP:443 — PrivateLink\nEndpoint Service"]
                AppTier["📦 Application Tier\nSG: allow NLB + ALB only\nHabanero Core Services"]
            end
            subgraph DataSubnets["🗂️ Private Data Subnets (10.1.20.0/24, 10.1.21.0/24)"]
                DataTier["🗄️ Data / Storage Services\nSG: allow App tier only\n+ VPC endpoint access"]
                S3EP["🔗 S3 Gateway Endpoint\n(no NAT, free, no public route)"]
                SecretsEP["🔗 Secrets Manager Interface EP\n(PrivateLink, no internet)"]
            end
        end

        subgraph MgmtVPC["🔧 Management VPC — 10.2.0.0/16"]
            SSM["🔒 Systems Manager\n(Session Manager only\nno SSH / no bastion)"]
            FlowLogs["📋 VPC Flow Logs\n→ CloudWatch Logs\n→ Metric Filters\n→ SNS Alarms"]
            GuardDuty["🔍 GuardDuty\n(VPC flow + DNS logs\nThreat intelligence feed)"]
            Config["📏 AWS Config\n(network compliance rules\nSG open-port detection)"]
        end

        subgraph DNS["🔍 Route53"]
            PublicZone["🌍 Public Hosted Zone\nhabanero-example.io"]
            PrivateZone["🔒 Private Hosted Zone\nhabanero.internal\n(all VPCs associated)"]
        end
    end

    AdminUser -->|"mTLS cert + AD auth\nport 443 TCP"| ClientVPN
    CustomerOnPrem -->|"IKEv2 tunnels\nBGP route exchange"| VGW
    VGW --> TGW
    ClientVPN --> TGW
    TGW <-->|"TGW attachment"| ServiceVPC
    TGW <-->|"TGW attachment"| MgmtVPC
    CustomerAWS -->|"AWS backbone\nno public internet"| NLB_pl
    PublicAdmin --> WAF
    WAF --> ALB_pub
    ALB_pub --> AppTier
    NLB_pl --> AppTier
    AppTier --> DataTier
    DataTier --> S3EP
    DataTier --> SecretsEP
    DNS --> ALB_pub
    PrivateZone -.->|CNAME| NLB_pl
```

---

## 2. Customer Onboarding — PrivateLink vs VPN Decision Flow

```mermaid
flowchart LR
    Start["New Customer\nOnboarding Request"] --> Q1{"Customer\nenvironment?"}

    Q1 -->|"AWS VPC\n(any region)"| PrivateLink["🔗 PrivateLink Path\nNLB Endpoint Service\nPer-customer SG isolation"]
    Q1 -->|"On-premises\ndata center"| Q2{"BGP\ncapable router?"}
    Q1 -->|"Azure / GCP"| IPSEC["🔒 IPsec VPN\n(IKEv2, static routes)\nAzure VPN GW / Cloud VPN"]

    Q2 -->|"Yes"| BGPVPN["🔒 Site-to-Site VPN\n(BGP dynamic routing)\nAuto-failover between tunnels"]
    Q2 -->|"No"| StaticVPN["🔒 Site-to-Site VPN\n(static routing)\nManual route config"]

    PrivateLink --> Isolated["✅ Tenant Isolated\nNo route exposure\nNo CIDR conflict risk\nWorks with overlapping IPs"]
    BGPVPN --> RouteFilter["⚠️ Add BGP Route Filters\nprevent route leakage\nbetween customer VRFs"]
    StaticVPN --> RouteFilter
    IPSEC --> RouteFilter
    RouteFilter --> Operational["✅ Customer Operational"]
    Isolated --> Operational
```

---

## 3. Zero Trust Security Group Chain

```mermaid
flowchart LR
    Internet["🌐 Internet\n0.0.0.0/0"] -->|"TCP 443 only"| WAF_SG["🛡️ WAF + ALB SG\nIngress: 0.0.0.0/0:443\nEgress: App SG only"]

    NLB_CIDR["🔗 PrivateLink NLB\n(no SG — NLB passthrough)"] -->|"TCP 443"| App_SG

    WAF_SG -->|"TCP 8080"| App_SG["📦 App Tier SG\nIngress: ALB SG + NLB subnet CIDRs\nEgress: Data SG + VPC endpoints only"]
    App_SG -->|"TCP 5432/3306"| Data_SG["🗄️ Data Tier SG\nIngress: App SG only\nEgress: S3 endpoint + Secrets EP"]

    ClientVPN_CIDR["🔑 Client VPN Pool\n172.16.0.0/22"] -->|"TCP 443\n(admin paths only)"| Mgmt_SG["🔧 Management SG\nIngress: Client VPN CIDR only\nEgress: SSM endpoints only"]

    note1["❌ NO inbound SSH (port 22) anywhere\n❌ NO 0.0.0.0/0 on data or app tier\n❌ NO security groups referencing 0.0.0.0/0 except WAF/ALB"]
```

---

## 4. VPN Tunnel — IKEv2 Handshake + BGP Route Exchange

```mermaid
sequenceDiagram
    actor Cust as 🏢 Customer Router
    participant CGW as AWS Customer GW
    participant TUN as IPsec Tunnel (IKEv2)
    participant VGW as AWS Virtual Private GW
    participant TGW as Transit Gateway
    participant SVC as Service VPC

    Note over Cust,SVC: Phase 1 — IKE SA (Authentication + Key Exchange)
    Cust->>TUN: IKE_INIT (DH group 14, AES-256-GCM)
    TUN-->>Cust: IKE response + certificates
    Cust->>TUN: IKE_AUTH (pre-shared key or cert)
    TUN-->>Cust: AUTH accepted — IKE SA established

    Note over Cust,SVC: Phase 2 — Child SA (Traffic Encryption)
    Cust->>TUN: CREATE_CHILD_SA
    TUN-->>Cust: Child SA established (AES-256-GCM-128)

    Note over Cust,SVC: BGP Session Over Tunnel
    Cust->>VGW: BGP OPEN (AS 65000 customer)
    VGW-->>Cust: BGP OPEN (AS 64512 AWS)
    Cust->>VGW: BGP UPDATE → advertise 10.100.0.0/16
    VGW->>TGW: Propagate customer route to TGW route table
    TGW-->>SVC: Route table updated — customer prefix reachable
    SVC-->>Cust: BGP UPDATE → advertise 10.1.0.0/16 (service VPC)

    Note over Cust,SVC: Tunnel 2 (standby) — same process, different AZ
    Note over Cust,SVC: Both tunnels up = active/active BGP ECMP
```

---

## 5. Network Monitoring — Flow Logs + Alert Pipeline

```mermaid
flowchart LR
    subgraph Sources["📡 Log Sources"]
        VPC_FL["VPC Flow Logs\n(Service + Mgmt VPC)\nACCEPT + REJECT both"]
        GD["GuardDuty Findings\nVPC + DNS logs\nThreat intel"]
        CT["CloudTrail\nAPI calls\n(SG changes, TGW changes)"]
    end

    subgraph Processing["⚙️ Processing"]
        CWL["CloudWatch Logs\n(90d retention)"]
        MetricFilter["Metric Filters\n- REJECT rate spikes\n- New outbound connections\n- Port scan patterns"]
        EventBridge["EventBridge\n(GuardDuty HIGH findings\nConfig rule violations)"]
    end

    subgraph Alerting["🚨 Alerting"]
        CWAlarm["CloudWatch Alarms\nSNS → Slack + PagerDuty"]
        ConfigRule["AWS Config Rules\n- no-unrestricted-ssh\n- vpc-sg-open-only-to-authorized-ports\n- vpc-flow-logs-enabled"]
    end

    Sources --> CWL
    CWL --> MetricFilter
    MetricFilter --> CWAlarm
    GD --> EventBridge
    CT --> EventBridge
    EventBridge --> CWAlarm
    ConfigRule --> CWAlarm
```
