# AWS Budgets: USD 5 and USD 20 monthly cost budgets (the Free Plan has no spend limit; these are the early warning).
# Alerts at 50/80/100% actual and 100% forecast. The e-mail list lives only in the git-ignored terraform.tfvars.
# The first two budgets in an account are free.

locals {
  budget_thresholds = [
    { pct = 50, type = "ACTUAL" },
    { pct = 80, type = "ACTUAL" },
    { pct = 100, type = "ACTUAL" },
    { pct = 100, type = "FORECASTED" },
  ]
  budget_has_emails = nonsensitive(length(var.budget_alert_emails) > 0)
}

resource "aws_budgets_budget" "monthly" {
  for_each = { for l in var.budget_limits_usd : tostring(l) => l }

  name         = "${local.name}-monthly-usd-${each.key}"
  budget_type  = "COST"
  limit_amount = format("%.2f", each.value)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = local.budget_has_emails ? local.budget_thresholds : []
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.pct
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.type
      subscriber_email_addresses = var.budget_alert_emails
    }
  }
}
