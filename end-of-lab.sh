#!/bin/bash
# end-of-lab.sh - End-of-Lab Sweep - checks only, never deletes
REGION="eu-central-1"
PROBLEMS=0
CLI="aws"
echo "=========================================="
echo "  End-of-Lab Sweep - Checking for billing"
echo "=========================================="
echo ""
check() {
  local num="$1" label="$2" result="$3"
  echo "$num. $label..."
  if [ -z "$result" ] || [ "$result" = "None" ]; then
    echo "   OK - empty"
  else
    echo "   WARNING - STILL RUNNING: $result"
    PROBLEMS=$((PROBLEMS+1))
  fi
}
check "1" "EKS clusters" "$($CLI eks list-clusters --region $REGION --query 'clusters' --output text)"
check "2" "NAT Gateways" "$($CLI ec2 describe-nat-gateways --region $REGION --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId' --output text)"
check "3" "Load Balancers (ALB)" "$($CLI elbv2 describe-load-balancers --region $REGION --query 'LoadBalancers[].LoadBalancerName' --output text)"
check "4" "RDS databases" "$($CLI rds describe-db-instances --region $REGION --query 'DBInstances[].DBInstanceIdentifier' --output text)"
check "5" "Unused Elastic IPs" "$($CLI ec2 describe-addresses --region $REGION --query 'Addresses[?AssociationId==null].PublicIp' --output text)"
check "6" "Unattached Volumes" "$($CLI ec2 describe-volumes --region $REGION --filters Name=status,Values=available --query 'Volumes[].VolumeId' --output text)"
check "7" "Route 53 Hosted Zones" "$($CLI route53 list-hosted-zones --query 'HostedZones[].Name' --output text)"
check "8" "CloudFront Distributions" "$($CLI cloudfront list-distributions --query 'DistributionList.Items[].Id' --output text)"
check "9" "ECR repositories" "$($CLI ecr describe-repositories --region $REGION --query 'repositories[].repositoryName' --output text 2>/dev/null)"
# 10. KMS - customer-managed + Enabled only (PendingDeletion keys are already deleting, ignore them)
KMS_CMK=""
for K in $($CLI kms list-keys --region $REGION --query 'Keys[].KeyId' --output text); do
  MGR=$($CLI kms describe-key --key-id "$K" --region $REGION --query 'KeyMetadata.KeyManager' --output text 2>/dev/null)
  STATE=$($CLI kms describe-key --key-id "$K" --region $REGION --query 'KeyMetadata.KeyState' --output text 2>/dev/null)
  if [ "$MGR" = "CUSTOMER" ] && [ "$STATE" = "Enabled" ]; then KMS_CMK="$KMS_CMK $K"; fi
done
check "10" "Customer-managed KMS keys" "$KMS_CMK"
check "11" "Secrets Manager secrets" "$($CLI secretsmanager list-secrets --region $REGION --query 'SecretList[].Name' --output text 2>/dev/null)"
check "12" "CloudWatch log groups" "$($CLI logs describe-log-groups --region $REGION --query 'logGroups[].logGroupName' --output text 2>/dev/null)"
echo ""
echo "=========================================="
if [ "$PROBLEMS" -eq 0 ]; then
  echo "  ALL CLEAR - Nothing billing. Safe to close laptop."
else
  echo "  WARNING - $PROBLEMS thing(s) still running!"
  echo "  Do NOT close laptop yet. Delete them first."
  echo "  Then run ~/end-of-lab.sh again until ALL CLEAR."
fi
echo "=========================================="
