# D2 front door: one internet-facing ALB, TLS with an ACM certificate for the apex and *.domain (DNS validated at
# Porkbun), host-based rules per service (in modules/service), a landing page as the default action.
#
# Two phases, switched by var.acm_dns_validated:
#   false  certificate requested (validation CNAME printed); HTTP:80 carries the host rules; no HTTPS listener yet.
#          ECS needs every target group attached to a listener, so the rules must live somewhere before DNS exists.
#   true   Terraform waits for ISSUED, creates HTTPS:443 (rules move there) and HTTP:80 only redirects to HTTPS.

resource "aws_lb" "main" {
  #checkov:skip=CKV_AWS_150:Deletion protection off on purpose: the stack must be destroyable in one command.
  #checkov:skip=CKV_AWS_91:Access logs need a log bucket and cost per GB; demo sessions use app logs instead.
  #checkov:skip=CKV2_AWS_28:WAF costs about 5 USD/month plus per-rule fees; gateway budgets and rate limits protect paid calls.
  #checkov:skip=CKV2_AWS_20:HTTP:80 redirects to HTTPS once acm_dns_validated=true (dynamic block checkov cannot evaluate); before that no certificate exists.
  name                       = "${local.name}-alb"
  internal                   = false
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb.id]
  subnets                    = aws_subnet.public[*].id
  idle_timeout               = 300 # SSE streams (reconcile, gateway, EKA answers) outlive the 60 s default
  drop_invalid_header_fields = true
  enable_deletion_protection = false
}

resource "aws_acm_certificate" "main" {
  domain_name               = var.domain
  subject_alternative_names = ["*.${var.domain}"]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # The apex and the wildcard share one validation record; de-duplicate for the owner's DNS checklist.
  acm_validation_records = distinct([
    for o in aws_acm_certificate.main.domain_validation_options : {
      name  = o.resource_record_name
      type  = o.resource_record_type
      value = o.resource_record_value
    }
  ])
}

resource "aws_acm_certificate_validation" "main" {
  count = var.acm_dns_validated ? 1 : 0

  certificate_arn         = aws_acm_certificate.main.arn
  validation_record_fqdns = [for r in local.acm_validation_records : r.name]

  timeouts {
    create = "30m"
  }
}

resource "aws_lb_listener" "https" {
  count = var.acm_dns_validated ? 1 : 0

  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.main[0].certificate_arn

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/html"
      message_body = local.landing_html
      status_code  = "200"
    }
  }

  lifecycle {
    precondition {
      condition     = length(local.landing_html) <= 1024
      error_message = "The landing page must be at most 1024 characters (ALB fixed-response limit)."
    }
  }
}

resource "aws_lb_listener" "http" {
  #checkov:skip=CKV_AWS_2:HTTP redirects to HTTPS once the certificate is issued; before that it is the pre-DNS phase.
  #checkov:skip=CKV_AWS_103:TLS policy applies to the HTTPS listener (TLS 1.2+/1.3); this one is plain HTTP.
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = var.acm_dns_validated ? [1] : []
    content {
      type = "redirect"
      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  dynamic "default_action" {
    for_each = var.acm_dns_validated ? [] : [1]
    content {
      type = "fixed-response"
      fixed_response {
        content_type = "text/html"
        message_body = local.landing_html
        status_code  = "200"
      }
    }
  }

  lifecycle {
    precondition {
      condition     = length(local.landing_html) <= 1024
      error_message = "The landing page must be at most 1024 characters (ALB fixed-response limit)."
    }
  }
}

locals {
  # Every host rule and block rule attaches here.
  rules_listener_arn = var.acm_dns_validated ? aws_lb_listener.https[0].arn : aws_lb_listener.http.arn
}

# ------------------------------------------------------------------------------------------- block rules (first)

# reconcile-ai permits /actuator/prometheus on its public port for scraping; Prometheus reaches it over Cloud Map,
# so the public never needs it.
resource "aws_lb_listener_rule" "block_metrics" {
  listener_arn = local.rules_listener_arn
  priority     = 10

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }

  condition {
    path_pattern {
      values = ["/actuator/prometheus", "/actuator/prometheus/*", "/metrics"]
    }
  }
}

# Keycloak admin console and master realm: optional allow-list first, then a hard 403 for everyone else.
resource "aws_lb_listener_rule" "keycloak_admin_allow" {
  count = length(var.keycloak_admin_allowed_cidrs) > 0 ? 1 : 0

  listener_arn = local.rules_listener_arn
  priority     = 20

  action {
    type             = "forward"
    target_group_arn = module.keycloak.target_group_arn
  }

  condition {
    host_header {
      values = [local.hosts.auth]
    }
  }
  condition {
    path_pattern {
      values = ["/admin/*", "/realms/master/*"]
    }
  }
  condition {
    source_ip {
      values = var.keycloak_admin_allowed_cidrs
    }
  }
}

resource "aws_lb_listener_rule" "keycloak_admin_deny" {
  listener_arn = local.rules_listener_arn
  priority     = 21

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Forbidden"
      status_code  = "403"
    }
  }

  condition {
    host_header {
      values = [local.hosts.auth]
    }
  }
  condition {
    path_pattern {
      values = ["/admin/*", "/realms/master/*"]
    }
  }
}
