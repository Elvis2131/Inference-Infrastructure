mock_provider "aws" {
  override_data {
    target = data.aws_region.current
    values = {
      region = "eu-north-1"
    }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = {
      account_id = "123456789012"
    }
  }

  override_data {
    target = data.aws_partition.current
    values = {
      partition = "aws"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_ssm_parameter" {
    defaults = {
      value = "ami-0123456789abcdef0"
    }
  }
}

variables {
  project    = "inference-test"
  vpc_id     = "vpc-0123456789abcdef0"
  subnet_ids = ["subnet-0123456789abcdef0", "subnet-0fedcba9876543210"]
}

run "default_private_cluster" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.name == "inference-test" && aws_eks_cluster.this.version == "1.37"
    error_message = "Cluster must be named after project and default to Kubernetes 1.37."
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_private_access == true && aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false
    error_message = "Cluster API endpoint must be private only."
  }

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API" && aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions == false
    error_message = "Cluster must use access entries only and must not grant the Terraform identity admin."
  }

  assert {
    condition     = aws_eks_cluster.this.encryption_config[0].resources == toset(["secrets"])
    error_message = "Kubernetes secrets must be envelope-encrypted with KMS."
  }

  assert {
    condition     = length(aws_eks_cluster.this.enabled_cluster_log_types) == 5
    error_message = "All control plane log types must be enabled by default."
  }

  assert {
    condition     = aws_cloudwatch_log_group.cluster[0].name == "/aws/eks/inference-test/cluster" && aws_cloudwatch_log_group.cluster[0].retention_in_days == 365
    error_message = "Control plane log group must use the EKS name and 365-day retention by default."
  }

  assert {
    condition     = aws_kms_key.this.enable_key_rotation == true
    error_message = "KMS key rotation must be enabled."
  }

  assert {
    condition = (
      aws_eks_node_group.this["system"].capacity_type == "ON_DEMAND" &&
      aws_eks_node_group.this["system"].instance_types == tolist(["m7g.large"]) &&
      aws_eks_node_group.this["system"].ami_type == "AL2023_ARM_64_STANDARD" &&
      length(aws_eks_node_group.this["system"].taint) == 0
    )
    error_message = "Default system group must be an untainted on-demand m7g.large (small) Graviton group."
  }

  assert {
    condition     = aws_eks_node_group.this["system"].scaling_config[0].min_size == 2 && aws_eks_node_group.this["system"].scaling_config[0].desired_size == 2
    error_message = "Default system group must run 2 nodes."
  }

  assert {
    condition = (
      aws_launch_template.node["system"].metadata_options[0].http_tokens == "required" &&
      aws_launch_template.node["system"].metadata_options[0].http_put_response_hop_limit == 1 &&
      aws_launch_template.node["system"].block_device_mappings[0].ebs[0].encrypted == "true" &&
      aws_launch_template.node["system"].block_device_mappings[0].ebs[0].volume_type == "gp3" &&
      aws_launch_template.node["system"].block_device_mappings[0].ebs[0].volume_size == 50
    )
    error_message = "Node launch template must enforce IMDSv2 (hop limit 1) and an encrypted 50 GiB gp3 root volume for cpu groups."
  }

  assert {
    condition     = length(aws_autoscaling_schedule.scale_up) == 0 && length(aws_autoscaling_schedule.scale_down) == 0
    error_message = "No schedules should exist when no node group defines one."
  }

  assert {
    condition     = length(aws_eks_access_entry.admin) == 0
    error_message = "With no admin_principal_arns the module must create no access entries (components such as the bastion bring their own)."
  }

  assert {
    condition     = output.ecr_pull_through_cache_registry == "123456789012.dkr.ecr.eu-north-1.amazonaws.com/ecr-public"
    error_message = "Pull-through cache registry output must point at the private registry prefix."
  }

  assert {
    condition     = length(aws_iam_role_policy.node_pull_through_cache) == 1
    error_message = "Node role must be allowed to import upstream images into the pull-through cache."
  }

  assert {
    condition     = toset(keys(aws_eks_addon.before_compute)) == toset(["vpc-cni", "kube-proxy", "eks-pod-identity-agent"]) && aws_eks_addon.coredns.addon_name == "coredns" && aws_eks_addon.ebs_csi.addon_name == "aws-ebs-csi-driver"
    error_message = "Core add-ons (vpc-cni, kube-proxy, pod identity agent, coredns, ebs csi) must be installed."
  }

  assert {
    condition = alltrue(concat(
      [for name, addon in aws_eks_addon.before_compute : addon.addon_version == var.addon_versions[name]],
      [
        aws_eks_addon.coredns.addon_version == "v1.14.7-eksbuild.42",
        aws_eks_addon.ebs_csi.addon_version == "v1.70.0-eksbuild.1",
        aws_eks_addon.before_compute["vpc-cni"].addon_version == "v1.23.3-eksbuild.2",
      ]
    ))
    error_message = "Every add-on must be installed at its pinned version from addon_versions."
  }

  assert {
    condition     = aws_eks_node_group.this["system"].release_version == "1.37.4-20261220"
    error_message = "Node groups must use the pinned AMI release for their node type."
  }
}

run "gpu_spot_group_with_office_hours_schedule" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "small", min = 2, max = 3, desired = 2 }
      gpu = {
        type          = "gpu"
        size          = "small"
        capacity_type = "SPOT"
        min           = 0
        max           = 2
        desired       = 0
        schedule = {
          timezone   = "Europe/Stockholm"
          scale_up   = { cron = "0 8 * * 1-5", desired = 1 }
          scale_down = { cron = "0 19 * * 1-5", desired = 0 }
        }
      }
    }
  }

  assert {
    condition     = aws_eks_node_group.this["gpu"].capacity_type == "SPOT" && aws_eks_node_group.this["gpu"].instance_types == tolist(["g6.xlarge", "g6.2xlarge"])
    error_message = "Spot GPU small must diversify across g6.xlarge and g6.2xlarge."
  }

  assert {
    condition     = aws_eks_node_group.this["gpu"].ami_type == "AL2023_x86_64_NVIDIA"
    error_message = "GPU groups must use the AL2023 NVIDIA AMI."
  }

  assert {
    condition = anytrue([
      for t in aws_eks_node_group.this["gpu"].taint :
      t.key == "nvidia.com/gpu" && t.value == "true" && t.effect == "NO_SCHEDULE"
    ])
    error_message = "GPU groups must carry the nvidia.com/gpu=true:NoSchedule taint."
  }

  assert {
    condition     = aws_eks_node_group.this["gpu"].labels["node-role"] == "gpu" && aws_eks_node_group.this["gpu"].labels["node-type"] == "gpu" && aws_eks_node_group.this["gpu"].labels["node-size"] == "small"
    error_message = "Node groups must be labelled with role, type and size."
  }

  assert {
    condition     = aws_launch_template.node["gpu"].block_device_mappings[0].ebs[0].volume_size == 200
    error_message = "GPU groups must default to a 200 GiB root volume."
  }

  assert {
    condition = (
      aws_autoscaling_schedule.scale_up["gpu"].recurrence == "0 8 * * 1-5" &&
      aws_autoscaling_schedule.scale_up["gpu"].desired_capacity == 1 &&
      aws_autoscaling_schedule.scale_up["gpu"].time_zone == "Europe/Stockholm" &&
      aws_autoscaling_schedule.scale_down["gpu"].recurrence == "0 19 * * 1-5" &&
      aws_autoscaling_schedule.scale_down["gpu"].desired_capacity == 0
    )
    error_message = "GPU schedule must scale up at 08:00 and down at 19:00 on weekdays in Europe/Stockholm."
  }

  assert {
    condition     = !contains(keys(aws_autoscaling_schedule.scale_up), "system")
    error_message = "Groups without a schedule must not get scheduled actions."
  }
}

run "gpu_group_per_availability_zone" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "small", min = 2, max = 3, desired = 2 }
      gpu = {
        type          = "gpu"
        size          = "small"
        capacity_type = "SPOT"
        per_az        = true
        min           = 0
        max           = 1
        desired       = 0
        schedule = {
          timezone   = "Europe/Stockholm"
          scale_up   = { cron = "0 8 * * 1-5", desired = 1 }
          scale_down = { cron = "0 19 * * 1-5", desired = 0 }
        }
      }
    }
  }

  assert {
    condition     = toset(keys(aws_eks_node_group.this)) == toset(["system", "gpu-az1", "gpu-az2"])
    error_message = "A per_az group must become one node group per subnet, keyed <name>-az<n>."
  }

  assert {
    condition = (
      aws_eks_node_group.this["gpu-az1"].subnet_ids == toset(["subnet-0123456789abcdef0"]) &&
      aws_eks_node_group.this["gpu-az2"].subnet_ids == toset(["subnet-0fedcba9876543210"]) &&
      length(aws_eks_node_group.this["system"].subnet_ids) == 2
    )
    error_message = "Each per_az node group must use exactly one subnet; other groups span every subnet."
  }

  assert {
    condition = alltrue([
      for k in ["gpu-az1", "gpu-az2"] :
      aws_eks_node_group.this[k].labels["node-role"] == "gpu" &&
      aws_eks_node_group.this[k].scaling_config[0].max_size == 1 &&
      aws_eks_node_group.this[k].instance_types == tolist(["g6.xlarge", "g6.2xlarge"])
    ])
    error_message = "Every zonal node group must keep the group's role label, per-zone sizes and instance types."
  }

  assert {
    condition     = length(aws_launch_template.node) == 2
    error_message = "Zonal node groups must share their group's launch template."
  }

  assert {
    condition = (
      toset(keys(aws_autoscaling_schedule.scale_up)) == toset(["gpu-az1", "gpu-az2"]) &&
      aws_autoscaling_schedule.scale_up["gpu-az1"].desired_capacity == 1 &&
      aws_autoscaling_schedule.scale_up["gpu-az2"].desired_capacity == 1
    )
    error_message = "Each zonal node group must get its own scheduled actions with the per-zone size."
  }
}

run "on_demand_takes_first_instance_type_only" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "medium", min = 1, max = 2, desired = 1 }
      gpu    = { type = "gpu", size = "large", min = 0, max = 1, desired = 0, disk_size_gb = 300 }
    }
  }

  assert {
    condition     = aws_eks_node_group.this["system"].instance_types == tolist(["m7g.xlarge"]) && aws_eks_node_group.this["gpu"].instance_types == tolist(["g6e.xlarge"])
    error_message = "ON_DEMAND groups must use only the first instance type of their size."
  }

  assert {
    condition     = aws_launch_template.node["gpu"].block_device_mappings[0].ebs[0].volume_size == 300
    error_message = "disk_size_gb must override the default root volume size."
  }
}

run "admin_principals_get_access_entries" {
  command = plan

  variables {
    admin_principal_arns = ["arn:aws:iam::123456789012:role/platform-ci"]
  }

  assert {
    condition     = aws_eks_access_entry.admin["arn:aws:iam::123456789012:role/platform-ci"].principal_arn == "arn:aws:iam::123456789012:role/platform-ci"
    error_message = "admin_principal_arns must receive access entries."
  }

  assert {
    condition     = aws_eks_access_policy_association.admin["arn:aws:iam::123456789012:role/platform-ci"].policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
    error_message = "admin_principal_arns must be associated with AmazonEKSClusterAdminPolicy."
  }
}

run "no_pull_through_cache" {
  command = plan

  variables {
    enable_ecr_pull_through_cache = false
  }

  assert {
    condition     = length(aws_iam_role_policy.node_pull_through_cache) == 0 && output.ecr_pull_through_cache_registry == null
    error_message = "Disabling the pull-through cache must remove the node permissions and the output."
  }
}

run "control_plane_logging_disabled" {
  command = plan

  variables {
    enable_cloudwatch_logs = false
  }

  assert {
    condition     = length(aws_eks_cluster.this.enabled_cluster_log_types) == 0
    error_message = "enable_cloudwatch_logs = false must disable all control plane log types."
  }

  assert {
    condition     = length(aws_cloudwatch_log_group.cluster) == 0
    error_message = "No log group may be created when control plane logging is disabled."
  }
}

run "selected_log_types_with_short_retention" {
  command = plan

  variables {
    cluster_log_types          = ["audit", "authenticator"]
    cluster_log_retention_days = 7
  }

  assert {
    condition     = aws_eks_cluster.this.enabled_cluster_log_types == toset(["audit", "authenticator"]) && aws_cloudwatch_log_group.cluster[0].retention_in_days == 7
    error_message = "Selected log types must be enabled with the configured retention."
  }
}

run "reject_logging_enabled_without_log_types" {
  command = plan

  variables {
    enable_cloudwatch_logs = true
    cluster_log_types      = []
  }

  expect_failures = [var.cluster_log_types]
}

run "reject_sts_session_arn_as_admin" {
  command = plan

  variables {
    admin_principal_arns = ["arn:aws:sts::123456789012:assumed-role/Admin/session"]
  }

  expect_failures = [var.admin_principal_arns]
}

run "reject_unknown_tshirt_size" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "huge", min = 2, max = 3, desired = 2 }
    }
  }

  expect_failures = [var.node_groups]
}

run "reject_desired_above_max" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "small", min = 1, max = 2, desired = 3 }
    }
  }

  expect_failures = [var.node_groups]
}

run "reject_schedule_desired_outside_bounds" {
  command = plan

  variables {
    node_groups = {
      system = { type = "cpu", size = "small", min = 2, max = 3, desired = 2 }
      gpu = {
        type    = "gpu"
        size    = "small"
        min     = 0
        max     = 1
        desired = 0
        schedule = {
          timezone   = "Europe/Stockholm"
          scale_up   = { cron = "0 8 * * 1-5", desired = 2 }
          scale_down = { cron = "0 19 * * 1-5", desired = 0 }
        }
      }
    }
  }

  expect_failures = [var.node_groups]
}

run "reject_no_always_on_cpu_group" {
  command = plan

  variables {
    node_groups = {
      gpu = { type = "gpu", size = "small", min = 1, max = 2, desired = 1 }
    }
  }

  expect_failures = [var.node_groups]
}

run "reject_single_subnet" {
  command = plan

  variables {
    subnet_ids = ["subnet-0123456789abcdef0"]
  }

  expect_failures = [var.subnet_ids]
}

run "network_observability_disabled_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_eks_addon.network_flow_monitor) == 0 &&
      length(aws_networkflowmonitor_monitor.this) == 0 &&
      length(aws_iam_role.network_flow_monitor) == 0
    )
    error_message = "No Network Flow Monitor resources may be created unless enable_network_observability is true."
  }

  assert {
    condition     = output.network_flow_monitor_arn == null
    error_message = "network_flow_monitor_arn must be null when network observability is disabled."
  }
}

run "network_observability_enabled" {
  command = plan

  variables {
    enable_network_observability   = true
    network_flow_monitor_scope_arn = "arn:aws:networkflowmonitor:eu-north-1:123456789012:scope/0a1b2c3d-1111-2222-3333-444455556666"
  }

  assert {
    condition     = aws_eks_addon.network_flow_monitor[0].addon_name == "aws-network-flow-monitoring-agent"
    error_message = "The Network Flow Monitor agent add-on must be installed."
  }

  assert {
    condition     = one(aws_eks_addon.network_flow_monitor[0].pod_identity_association).service_account == "aws-network-flow-monitor-agent-service-account"
    error_message = "The agent must use EKS Pod Identity with its own service account."
  }

  assert {
    condition = contains(
      jsondecode(aws_eks_addon.network_flow_monitor[0].configuration_values).tolerations,
      { key = "nvidia.com/gpu", operator = "Exists", effect = "NoSchedule" }
    )
    error_message = "The agent must tolerate the GPU taint so it runs on the inference nodes."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.network_flow_monitor[0].policy_arn == "arn:aws:iam::aws:policy/CloudWatchNetworkFlowMonitorAgentPublishPolicy"
    error_message = "The agent role must have the Network Flow Monitor publish policy."
  }

  assert {
    condition     = aws_networkflowmonitor_monitor.this[0].scope_arn == var.network_flow_monitor_scope_arn
    error_message = "The monitor must be created in the account's scope from account/."
  }

  assert {
    condition     = aws_eks_addon.network_flow_monitor[0].addon_version == "v1.1.9-eksbuild.3"
    error_message = "The agent add-on must use its pinned version."
  }

  assert {
    condition     = one(aws_networkflowmonitor_monitor.this[0].local_resource).type == "AWS::EKS::Cluster"
    error_message = "The monitor must watch the EKS cluster."
  }

  assert {
    condition = (
      one(aws_networkflowmonitor_monitor.this[0].remote_resource).type == "AWS::Region" &&
      one(aws_networkflowmonitor_monitor.this[0].remote_resource).identifier == "eu-north-1"
    )
    error_message = "The monitor's remote resource must be the cluster's own region."
  }

  assert {
    condition     = aws_networkflowmonitor_monitor.this[0].monitor_name == "inference-test-monitor"
    error_message = "The monitor must be named after the cluster."
  }
}

run "reject_network_observability_without_scope" {
  command = plan

  variables {
    enable_network_observability = true
  }

  expect_failures = [var.network_flow_monitor_scope_arn]
}

run "reject_ami_release_for_another_kubernetes_version" {
  command = plan

  variables {
    ami_release_versions = { cpu = "1.36.9-20261220", gpu = "1.37.4-20261220" }
  }

  expect_failures = [var.ami_release_versions]
}

run "reject_kube_proxy_for_another_kubernetes_version" {
  command = plan

  variables {
    addon_versions = {
      "vpc-cni"                           = "v1.23.3-eksbuild.2"
      "kube-proxy"                        = "v1.36.5-eksbuild.1"
      "eks-pod-identity-agent"            = "v1.4.1-eksbuild.3"
      "coredns"                           = "v1.14.7-eksbuild.42"
      "aws-ebs-csi-driver"                = "v1.70.0-eksbuild.1"
      "aws-network-flow-monitoring-agent" = "v1.1.9-eksbuild.3"
    }
  }

  expect_failures = [var.addon_versions]
}

run "reject_missing_addon_version" {
  command = plan

  variables {
    addon_versions = { "vpc-cni" = "v1.23.3-eksbuild.2" }
  }

  expect_failures = [var.addon_versions]
}
