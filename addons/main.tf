terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
    helm = { source = "hashicorp/helm", version = "~> 2.0" }
  }
  backend "s3" {
    bucket = "example-<account-id>-tfstate"
    key = "addons/terraform.tfstate"
    region = "eu-central-1"
    use_lockfile = true
  }
}
provider "aws" { region = "eu-central-1" }
provider "helm" {
  kubernetes {
    host = var.cluster_endpoint
    cluster_ca_certificate = base64decode(var.cluster_ca)
    exec { api_version = "client.authentication.k8s.io/v1beta1" command = "aws" args = ["eks", "get-token", "--cluster-name", var.cluster_name] }
  }
}
variable "cluster_name" { description = "EKS cluster name" }
variable "cluster_endpoint" { description = "EKS endpoint" }
variable "cluster_ca" { description = "Base64 CA" }
variable "vpc_id" { description = "VPC ID" }
variable "oidc_provider_arn" { description = "OIDC provider ARN from EKS" }
variable "oidc_provider_url" { description = "OIDC provider URL without https://" }
resource "aws_iam_role" "lb_controller" {
  name = "hello-lb-controller"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Federated = var.oidc_provider_arn }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = { StringEquals = { "${var.oidc_provider_url}:sub" = "system:serviceaccount:kube-system:aws-load-balancer-controller" } }
    }]
  })
}
resource "aws_iam_policy" "lb_controller" {
  name = "hello-lb-controller-policy"
  policy = file("${path.module}/lb-controller-policy.json")
}
resource "aws_iam_role_policy_attachment" "lb_controller" {
  role = aws_iam_role.lb_controller.name
  policy_arn = aws_iam_policy.lb_controller.arn
}
resource "helm_release" "lb_controller" {
  name = "aws-load-balancer-controller"
  repository = "https://aws.github.io/eks-charts"
  chart = "aws-load-balancer-controller"
  namespace = "kube-system"
  set { name = "clusterName" value = var.cluster_name }
  set { name = "serviceAccount.create" value = "true" }
  set { name = "serviceAccount.name" value = "aws-load-balancer-controller" }
  set { name = "serviceAccount.annotations.eks\.amazonaws\.com/role-arn" value = aws_iam_role.lb_controller.arn }
}
