# ── Application Load Balancer (HTTPS/TLS 1.3, WAF fronted) ───────────────────

resource "aws_lb" "alb" {
  name               = "${var.environment}-habanero-alb"
  internal           = false   # Internet-facing; WAF rules control what passes through
  load_balancer_type = "application"
  security_groups    = [var.alb_security_group_id]
  subnets            = var.service_public_subnet_ids

  enable_deletion_protection = var.environment == "prod" ? true : false
  idle_timeout               = 60

  access_logs {
    bucket  = aws_s3_bucket.alb_logs.bucket
    prefix  = "alb"
    enabled = true
  }

  tags = merge(var.tags, { Name = "${var.environment}-alb" })
}

# ALB HTTPS Listener — TLS 1.3 only, ACM certificate
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.alb.arn
  port              = "443"
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"  # TLS 1.3 preferred, 1.2 min
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# HTTP → HTTPS redirect
resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.alb.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_target_group" "app" {
  name        = "${var.environment}-app-tg"
  port        = var.app_port
  protocol    = "HTTP"
  vpc_id      = var.service_vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = merge(var.tags, { Name = "${var.environment}-app-tg" })
}

# ── WAF v2 (OWASP Core + Known Bad Inputs + IP Reputation) ───────────────────

resource "aws_wafv2_web_acl" "this" {
  name        = "${var.environment}-habanero-waf"
  description = "WAF protecting ALB — OWASP Core, Known Bad Inputs, IP Reputation list"
  scope       = "REGIONAL"

  default_action { allow {} }

  # AWS Managed Rule: Core Rule Set (OWASP Top 10)
  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 10
    override_action { none {} }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "CommonRuleSetMetric"
      sampled_requests_enabled   = true
    }
  }

  # AWS Managed Rule: Known Bad Inputs
  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 20
    override_action { none {} }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "KnownBadInputsMetric"
      sampled_requests_enabled   = true
    }
  }

  # AWS Managed Rule: Amazon IP Reputation List
  rule {
    name     = "AWSManagedRulesAmazonIpReputationList"
    priority = 30
    override_action { none {} }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesAmazonIpReputationList"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "IPReputationMetric"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.environment}HabaneroWAF"
    sampled_requests_enabled   = true
  }

  tags = var.tags
}

resource "aws_wafv2_web_acl_association" "alb" {
  resource_arn = aws_lb.alb.arn
  web_acl_arn  = aws_wafv2_web_acl.this.arn
}

# ── Network Load Balancer (PrivateLink backing — internal) ───────────────────
# NLBs do NOT support Security Groups — NLB subnet CIDRs added to App SG instead

resource "aws_lb" "nlb" {
  name               = "${var.environment}-habanero-nlb"
  internal           = true   # Never internet-exposed; PrivateLink consumers only
  load_balancer_type = "network"
  subnets            = var.service_private_subnet_ids

  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.environment == "prod" ? true : false

  tags = merge(var.tags, { Name = "${var.environment}-nlb" })
}

resource "aws_lb_listener" "nlb_tcp" {
  load_balancer_arn = aws_lb.nlb.arn
  port              = "443"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nlb_app.arn
  }
}

resource "aws_lb_target_group" "nlb_app" {
  name        = "${var.environment}-nlb-app-tg"
  port        = var.app_port
  protocol    = "TCP"
  vpc_id      = var.service_vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    protocol            = "HTTP"
    path                = "/health"
    port                = "traffic-port"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 30
  }

  tags = merge(var.tags, { Name = "${var.environment}-nlb-app-tg" })
}

# ── VPC Endpoint Service (PrivateLink) ────────────────────────────────────────

resource "aws_vpc_endpoint_service" "this" {
  acceptance_required        = true   # Manual approval per customer endpoint request
  network_load_balancer_arns = [aws_lb.nlb.arn]

  # Allow specific customer AWS accounts to request endpoints
  # (per-account allowlist — principal must still be approved after requesting)
  allowed_principals = [for account_id in var.privatelink_customers : "arn:aws:iam::${account_id}:root"]

  tags = merge(var.tags, { Name = "${var.environment}-endpoint-service" })
}

# ── ALB Access Log Bucket ─────────────────────────────────────────────────────

data "aws_elb_service_account" "main" {}
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "alb_logs" {
  bucket        = "${var.environment}-habanero-alb-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = var.environment != "prod"

  tags = merge(var.tags, { Name = "${var.environment}-alb-logs" })
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  rule {
    id     = "expire-alb-logs"
    status = "Enabled"
    expiration { days = 90 }
    filter { prefix = "alb/" }
  }
}

resource "aws_s3_bucket_policy" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = data.aws_elb_service_account.main.arn }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.alb_logs.arn}/alb/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
    }]
  })
}

resource "aws_s3_bucket_public_access_block" "alb_logs" {
  bucket                  = aws_s3_bucket.alb_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
