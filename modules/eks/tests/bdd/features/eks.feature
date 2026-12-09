Feature: Private EKS cluster for GPU inference

  Scenario: Default cluster is private, encrypted and administered only through the bastion
    Given an EKS cluster for project "inference-dev" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    When the EKS configuration is planned
    Then the Kubernetes API endpoint should be private only with secrets encrypted by KMS
    And node group "system" should use instance types "m7g.large" with AMI "AL2023_ARM_64_STANDARD"
    And a private SSM-only bastion should be the only cluster admin
    And public ECR images should be pulled through the "ecr-public" cache

  Scenario: Spot GPU group runs only during office hours
    Given an EKS cluster for project "inference-dev" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    And a SPOT gpu node group "gpu" of size "small" scaling 0..2 with 0 desired
    And node group "gpu" scales to 1 at "0 8 * * 1-5" and to 0 at "0 19 * * 1-5" in timezone "Europe/Stockholm"
    When the EKS configuration is planned
    Then node group "gpu" should use instance types "g6.xlarge,g6.2xlarge" with AMI "AL2023_x86_64_NVIDIA"
    And node group "gpu" should be tainted "nvidia.com/gpu=true:NoSchedule"
    And node group "gpu" should be scheduled up to 1 at "0 8 * * 1-5" and down to 0 at "0 19 * * 1-5" in "Europe/Stockholm"

  Scenario: T-shirt sizes map to larger instances for on-demand groups
    Given an EKS cluster for project "inference-prod" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "large" scaling 2..4 with 2 desired
    And an ON_DEMAND gpu node group "gpu" of size "xlarge" scaling 1..2 with 1 desired
    When the EKS configuration is planned
    Then node group "system" should use instance types "m7g.2xlarge" with AMI "AL2023_ARM_64_STANDARD"
    And node group "gpu" should use instance types "g6e.12xlarge" with AMI "AL2023_x86_64_NVIDIA"

  Scenario: Without a bastion, explicit admin principals administer the cluster
    Given an EKS cluster for project "inference-ci" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    And the bastion host is disabled
    And admin principals "arn:aws:iam::123456789012:role/platform-ci"
    When the EKS configuration is planned
    Then "arn:aws:iam::123456789012:role/platform-ci" should be a cluster admin and no bastion should exist

  Scenario: Disabling the bastion without admin principals is rejected
    Given an EKS cluster for project "inference-locked" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    And the bastion host is disabled
    When the EKS configuration is planned
    Then the plan should be rejected for invalid admin_principal_arns

  Scenario: A cluster with only GPU nodes is rejected because add-ons need untainted nodes
    Given an EKS cluster for project "inference-gpu-only" on Kubernetes "1.37"
    And a SPOT gpu node group "gpu" of size "small" scaling 1..2 with 1 desired
    When the EKS configuration is planned
    Then the plan should be rejected for invalid node_groups
