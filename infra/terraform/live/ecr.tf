# One private repository per image built by the owner. Public images (redis, postgres client) are pulled from ECR
# Public and need no repository here. prometheus and alertmanager are thin images (public base + baked config) built
# from platform/observability/cloud/. usage-aggregator is not deployed: it only consumes Kafka, which stays off.

resource "aws_ecr_repository" "this" {
  #checkov:skip=CKV_AWS_136:AES256 (AWS-managed) encryption; a KMS CMK adds cost and a 7-day deletion wait.
  for_each = toset(local.ecr_repositories)

  name                 = each.key
  image_tag_mutability = "IMMUTABLE" # tag = git sha; a tag can never point at a different image
  force_delete         = true        # destroy works with images inside

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep the last 5 images (ops-agent keeps a base and a cloud image per build)"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 5
      }
      action = { type = "expire" }
    }]
  })
}
