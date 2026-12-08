Feature: Friendly AWS EKS Inference Network Module
  As an infrastructure user
  I want to size my VPC by estimated resources, pick subnet counts, enable endpoints by alias, and append central tags
  So that I can deploy private EKS inference networks without deep VPC CIDR knowledge

  Scenario: Auto-size VPC and subnets from estimated resources with default endpoints
    Given a network configuration for project "inference-bdd" with 200 estimated resources
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then the VPC should have CIDR "10.0.0.0/22" with DNS support and DNS hostnames enabled
    And 2 public subnets and 2 private subnets should exist across 2 availability zones
    And public and private subnets should carry EKS load balancer discovery tags

  Scenario: Scale subnet counts across multiple availability zones with custom endpoints and appended tags
    Given a network configuration for project "inference-scale" with 300 estimated resources
    And 2 public subnets and 3 private subnets
    And default endpoints disabled with enabled endpoints "s3,ecr,sts"
    And additional tag "Owner" set to "ml-platform"
    When the Terraform configuration is applied with mocks in region "us-east-1"
    Then 2 public subnets and 3 private subnets should exist across 3 availability zones
    And 2 NAT gateways should be provisioned
    And an S3 Gateway endpoint should be attached to all 3 private route tables
    And Interface endpoints with private DNS should exist for "ecr.api,ecr.dkr,sts"
    And the VPC should carry central tag "Project" as "inference-scale" and "Owner" as "ml-platform"

  Scenario: Append additional service prefix endpoints while keeping default endpoints enabled
    Given a network configuration for project "inference-extra-ep" with 200 estimated resources
    And enabled endpoints "bedrock,kms"
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then Interface endpoints with private DNS should exist for "ecr.api,ecr.dkr,eks,eks-auth,ec2,sts,logs,elasticloadbalancing,autoscaling,ssm,ssmmessages,ec2messages,bedrock,bedrock-runtime,kms"

  Scenario: Provision default private-network EKS endpoints with VPC-scoped HTTPS security
    Given a network configuration for project "inference-endpoints" with 200 estimated resources
    When the Terraform configuration is applied with mocks in region "us-east-1"
    Then an S3 Gateway endpoint should be attached to all 2 private route tables
    And Interface endpoints with private DNS should exist for "ecr.api,ecr.dkr,eks,eks-auth,ec2,sts,logs,elasticloadbalancing,autoscaling,ssm,ssmmessages,ec2messages"
    And the endpoint security group should allow TCP port 443 from the VPC CIDR

  Scenario: Support isolated air-gapped inference mode without NAT gateways or endpoints
    Given a network configuration for project "inference-isolated" with NAT gateways disabled and endpoints ""
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then 0 NAT gateways should be provisioned
    And 0 VPC endpoints should be provisioned

  Scenario: Reject invalid estimated resources below 1
    Given a network configuration for project "inference-bad-size" with 0 estimated resources
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then planning should fail validation on variable "estimated_resources"

  Scenario: Reject cross-region availability zones
    Given a network configuration for project "inference-bad-az" with availability zones "us-east-1a" and "us-west-2b"
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then planning should fail validation on variable "availability_zones"

  Scenario: Reject overlapping public and private CIDR overrides
    Given a network configuration for project "inference-overlap" with VPC CIDR "10.0.0.0/16"
    And explicit public CIDRs "10.0.1.0/24,10.0.2.0/24" and private CIDRs "10.0.2.0/24,10.0.3.0/24"
    When the Terraform configuration is planned in region "us-east-1" across zones "us-east-1a" and "us-east-1b"
    Then planning should fail validation on resource "aws_vpc.this"
