terraform {
  required_providers { aws = { source = "hashicorp/aws", version = "~> 5.0" } }
  backend "s3" {
    bucket = "example-<account-id>-tfstate"
    key = "ecr-oidc/terraform.tfstate"
    region = "eu-central-1"
    use_lockfile = true
  }
}
provider "aws" { region = "eu-central-1" }
data "aws_caller_identity" "current" {}
variable "owner_id" { description = "GitHub owner numeric ID - from token sub, not username" }
variable "repo_id" { description = "GitHub repo numeric ID - from token sub" }
variable "owner_name" { description = "GitHub owner name, for readability only" }
variable "repo_name" { description = "GitHub repo name" }
resource "aws_ecr_repository" "hello_app" { name = "hello-app" }
resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea"]
}
resource "aws_iam_role" "github_ecr_push" {
  name = "hello-github-ecr-push"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:${var.owner_name}@${var.owner_id}/${var.repo_name}@${var.repo_id}:ref:refs/heads/main"
        }
      }
    }]
  })
}
resource "aws_iam_policy" "ecr_push" {
  name = "hello-ecr-push"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:CompleteLayerUpload", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"], Resource = aws_ecr_repository.hello_app.arn }
    ]
  })
}
resource "aws_iam_role_policy_attachment" "ecr_push" {
  role = aws_iam_role.github_ecr_push.name
  policy_arn = aws_iam_policy.ecr_push.arn
}
output "role_arn" { value = aws_iam_role.github_ecr_push.arn }
output "repository_url" { value = aws_ecr_repository.hello_app.repository_url }
