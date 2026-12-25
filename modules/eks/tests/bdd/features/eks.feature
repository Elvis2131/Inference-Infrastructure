Feature: Private EKS cluster for GPU inference

  Scenario: Default cluster is private and encrypted, with no implicit administrators
    Given an EKS cluster for project "inference-dev" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    When the EKS configuration is planned
    Then the Kubernetes API endpoint should be private only with secrets encrypted by KMS
    And node group "system" should use instance types "m7g.large" with AMI "AL2023_ARM_64_STANDARD"
    And no identity should be a cluster admin by default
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

  Scenario: Explicit admin principals administer the cluster
    Given an EKS cluster for project "inference-ci" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    And admin principals "arn:aws:iam::123456789012:role/platform-ci"
    When the EKS configuration is planned
    Then "arn:aws:iam::123456789012:role/platform-ci" should be a cluster admin

  Scenario: A cluster with only GPU nodes is rejected because add-ons need untainted nodes
    Given an EKS cluster for project "inference-gpu-only" on Kubernetes "1.37"
    And a SPOT gpu node group "gpu" of size "small" scaling 1..2 with 1 desired
    When the EKS configuration is planned
    Then the plan should be rejected for invalid node_groups

  Scenario: Node AMIs must be pinned to a release of the cluster's Kubernetes version
    Given an EKS cluster for project "inference-ami" on Kubernetes "1.37"
    And an ON_DEMAND cpu node group "system" of size "small" scaling 2..3 with 2 desired
    And node AMI releases "1.36.9-20261220" for cpu and "1.37.4-20261220" for gpu
    When the EKS configuration is planned
    Then the plan should be rejected for invalid ami_release_versions
