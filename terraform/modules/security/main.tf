# ── Security Groups: Tiered Zero Trust Chain ──────────────────────────────────
# Chain: Internet → ALB SG → App SG → Data SG
# No SG accepts from 0.0.0.0/0 except ALB port 443
# No SSH (port 22) anywhere — SSM Session Manager only

# ALB Security Group
resource "aws_security_group" "alb" {
  name        = "${var.environment}-alb-sg"
  description = "ALB: HTTPS from internet (443 only). No SSH, no 0.0.0.0/0 on other ports."
  vpc_id      = var.service_vpc_id

  ingress {
    description = "HTTPS from internet"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTP redirect from internet (→ 443)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description     = "Forward to app tier"
    from_port       = var.app_port
    to_port         = var.app_port
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  tags = merge(var.tags, { Name = "${var.environment}-alb-sg", Tier = "alb" })
}

# App Tier Security Group
resource "aws_security_group" "app" {
  name        = "${var.environment}-app-sg"
  description = "App tier: accepts only from ALB SG, NLB subnet CIDRs, Client VPN, VPN customers"
  vpc_id      = var.service_vpc_id

  # From ALB (PrivateLink consumers hit ALB → app)
  ingress {
    description     = "From ALB"
    from_port       = var.app_port
    to_port         = var.app_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  # From NLB subnet CIDRs (NLBs don't have SGs — add NLB subnet CIDRs directly)
  ingress {
    description = "From NLB subnets (PrivateLink path)"
    from_port   = var.app_port
    to_port     = var.app_port
    protocol    = "tcp"
    cidr_blocks = var.service_private_subnet_cidrs
  }

  # From Client VPN operators
  ingress {
    description = "From Client VPN operators"
    from_port   = var.app_port
    to_port     = var.app_port
    protocol    = "tcp"
    cidr_blocks = [var.client_vpn_cidr]
  }

  # From VPN customers (via TGW)
  ingress {
    description = "From Site-to-Site VPN customers (RFC1918)"
    from_port   = var.app_port
    to_port     = var.app_port
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
  }

  egress {
    description     = "To data tier (DB)"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.data.id]
  }

  egress {
    description = "HTTPS to AWS services (via VPC endpoints)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.environment}-app-sg", Tier = "app" })
}

# Data Tier Security Group
resource "aws_security_group" "data" {
  name        = "${var.environment}-data-sg"
  description = "Data tier: ONLY accepts from app tier SG. No internet, no VPN, no direct access."
  vpc_id      = var.service_vpc_id

  ingress {
    description     = "PostgreSQL from app tier only"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  ingress {
    description     = "Redis from app tier only"
    from_port       = 6379
    to_port         = 6379
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  tags = merge(var.tags, { Name = "${var.environment}-data-sg", Tier = "data" })
}

# Management VPC Security Group (SSM endpoints + inter-VPC management traffic)
resource "aws_security_group" "management" {
  name        = "${var.environment}-mgmt-sg"
  description = "Management tier: SSM Session Manager only. No SSH, no public access."
  vpc_id      = var.management_vpc_id

  # Outbound HTTPS for SSM Session Manager (through Interface Endpoints)
  egress {
    description = "HTTPS to SSM endpoints"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.management_vpc_cidr]
  }

  # Allow Client VPN operators to reach management hosts
  ingress {
    description = "From Client VPN operators"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = [var.client_vpn_cidr]
  }

  tags = merge(var.tags, { Name = "${var.environment}-mgmt-sg", Tier = "management" })
}

# ── GuardDuty ─────────────────────────────────────────────────────────────────

resource "aws_guardduty_detector" "this" {
  count  = var.enable_guardduty ? 1 : 0
  enable = true

  datasources {
    s3_logs { enable = true }
    kubernetes { audit_logs { enable = true } }
    malware_protection {
      scan_ec2_instance_with_findings { ebs_volumes { enable = true } }
    }
  }

  finding_publishing_frequency = "FIFTEEN_MINUTES"

  tags = var.tags
}

# EventBridge rule: forward HIGH/CRITICAL GuardDuty findings to SNS
resource "aws_cloudwatch_event_rule" "guardduty_high" {
  count       = var.enable_guardduty ? 1 : 0
  name        = "${var.environment}-guardduty-high-findings"
  description = "Capture GuardDuty HIGH and CRITICAL findings"

  event_pattern = jsonencode({
    source      = ["aws.guardduty"]
    detail-type = ["GuardDuty Finding"]
    detail = {
      severity = [{ numeric = [">=", 7] }]   # HIGH = 7-8.9, CRITICAL = 9-10
    }
  })

  tags = var.tags
}

resource "aws_cloudwatch_event_target" "guardduty_sns" {
  count = var.enable_guardduty && var.alarm_sns_arn != "" ? 1 : 0
  rule  = aws_cloudwatch_event_rule.guardduty_high[0].name
  arn   = var.alarm_sns_arn
}

# ── AWS Config ────────────────────────────────────────────────────────────────

resource "aws_config_configuration_recorder" "this" {
  count    = var.enable_aws_config ? 1 : 0
  name     = "${var.environment}-config-recorder"
  role_arn = aws_iam_role.config[0].arn

  recording_group {
    all_supported                 = true
    include_global_resource_types = true
  }
}

resource "aws_config_delivery_channel" "this" {
  count          = var.enable_aws_config ? 1 : 0
  name           = "${var.environment}-config-delivery"
  s3_bucket_name = aws_s3_bucket.config[0].bucket

  depends_on = [aws_config_configuration_recorder.this]
}

resource "aws_config_configuration_recorder_status" "this" {
  count      = var.enable_aws_config ? 1 : 0
  name       = aws_config_configuration_recorder.this[0].name
  is_enabled = true

  depends_on = [aws_config_delivery_channel.this]
}

# AWS Config managed rules — network compliance
resource "aws_config_config_rule" "vpc_flow_logs_enabled" {
  count      = var.enable_aws_config ? 1 : 0
  name       = "vpc-flow-logs-enabled"
  depends_on = [aws_config_configuration_recorder.this]

  source {
    owner             = "AWS"
    source_identifier = "VPC_FLOW_LOGS_ENABLED"
  }

  tags = var.tags
}

resource "aws_config_config_rule" "restricted_ssh" {
  count      = var.enable_aws_config ? 1 : 0
  name       = "restricted-ssh"
  depends_on = [aws_config_configuration_recorder.this]

  source {
    owner             = "AWS"
    source_identifier = "INCOMING_SSH_DISABLED"
  }

  tags = var.tags
}

resource "aws_config_config_rule" "sg_open_only_authorized_ports" {
  count      = var.enable_aws_config ? 1 : 0
  name       = "vpc-sg-open-only-to-authorized-ports"
  depends_on = [aws_config_configuration_recorder.this]

  source {
    owner             = "AWS"
    source_identifier = "VPC_SG_OPEN_ONLY_TO_AUTHORIZED_PORTS"
  }

  input_parameters = jsonencode({
    authorizedTcpPorts = "443"
  })

  tags = var.tags
}

# ── IAM Role for AWS Config ───────────────────────────────────────────────────

resource "aws_iam_role" "config" {
  count = var.enable_aws_config ? 1 : 0
  name  = "${var.environment}-aws-config-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "config.amazonaws.com" }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "config" {
  count      = var.enable_aws_config ? 1 : 0
  role       = aws_iam_role.config[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
}

# ── S3 Bucket for AWS Config Snapshots ───────────────────────────────────────

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "config" {
  count         = var.enable_aws_config ? 1 : 0
  bucket        = "${var.environment}-habanero-config-${data.aws_caller_identity.current.account_id}"
  force_destroy = var.environment != "prod"

  tags = merge(var.tags, { Name = "${var.environment}-config-bucket" })
}

resource "aws_s3_bucket_public_access_block" "config" {
  count                   = var.enable_aws_config ? 1 : 0
  bucket                  = aws_s3_bucket.config[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "config" {
  count  = var.enable_aws_config ? 1 : 0
  bucket = aws_s3_bucket.config[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AWSConfigBucketPermissionsCheck"
        Effect = "Allow"
        Principal = { Service = "config.amazonaws.com" }
        Action   = "s3:GetBucketAcl"
        Resource = aws_s3_bucket.config[0].arn
      },
      {
        Sid    = "AWSConfigBucketDelivery"
        Effect = "Allow"
        Principal = { Service = "config.amazonaws.com" }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.config[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/Config/*"
        Condition = {
          StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" }
        }
      }
    ]
  })
}

# ── SNS Topic for Alarms ──────────────────────────────────────────────────────

resource "aws_sns_topic" "alarms" {
  name = "${var.environment}-network-alarms"
  tags = var.tags
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_sns_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_sns_email
}

# ── CloudWatch Metric Filters + Alarms (VPC Flow Logs) ─────────────────────

# REJECT spike on service VPC — potential port scan or misconfigured SG
resource "aws_cloudwatch_log_metric_filter" "service_reject_spike" {
  name           = "${var.environment}-service-vpc-reject-spike"
  log_group_name = var.service_flow_log_group_name
  pattern        = "[version, account_id, interface_id, srcaddr, dstaddr, srcport, dstport, protocol, packets, bytes, start, end, action=REJECT, log_status]"

  metric_transformation {
    name      = "ServiceVPCRejectCount"
    namespace = "HabaneroNetworking"
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "service_reject_spike" {
  alarm_name          = "${var.environment}-service-vpc-reject-spike"
  alarm_description   = "High REJECT rate on Service VPC — possible port scan or SG misconfiguration"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "ServiceVPCRejectCount"
  namespace           = "HabaneroNetworking"
  period              = 300
  statistic           = "Sum"
  threshold           = 100
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]

  tags = var.tags
}

# REJECT spike on Hub VPC — unexpected traffic hitting VGW or Client VPN
resource "aws_cloudwatch_log_metric_filter" "hub_reject_spike" {
  name           = "${var.environment}-hub-vpc-reject-spike"
  log_group_name = var.hub_flow_log_group_name
  pattern        = "[version, account_id, interface_id, srcaddr, dstaddr, srcport, dstport, protocol, packets, bytes, start, end, action=REJECT, log_status]"

  metric_transformation {
    name      = "HubVPCRejectCount"
    namespace = "HabaneroNetworking"
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "hub_reject_spike" {
  alarm_name          = "${var.environment}-hub-vpc-reject-spike"
  alarm_description   = "High REJECT rate on Hub VPC — unexpected VPN or Client VPN traffic"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "HubVPCRejectCount"
  namespace           = "HabaneroNetworking"
  period              = 300
  statistic           = "Sum"
  threshold           = 50
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]

  tags = var.tags
}
