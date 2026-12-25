locals {
  # T-shirt size -> instance types. Every type in a list has the same GPU; CPU and memory may be larger in later
  # entries, so size pod requests for the first (smallest) entry. ON_DEMAND groups use the first entry; SPOT groups
  # use the whole list for capacity diversity. Every type must be offered in each node subnet's AZ
  # (offerings differ per zone; check by zone ID with `aws ec2 describe-instance-type-offerings --location-type availability-zone-id`).
  instance_size_map = {
    cpu = {
      small  = ["m7g.large", "m6g.large"]     # 2 vCPU,  8 GiB  (Graviton / arm64)
      medium = ["m7g.xlarge", "m6g.xlarge"]   # 4 vCPU, 16 GiB
      large  = ["m7g.2xlarge", "m6g.2xlarge"] # 8 vCPU, 32 GiB
      xlarge = ["m7g.4xlarge", "m6g.4xlarge"] # 16 vCPU, 64 GiB
    }
    gpu = {
      small  = ["g6.xlarge", "g6.2xlarge"]  # 1x 24 GB L4, 4 vCPU / 16 GiB (g6.2xlarge: 8 vCPU / 32 GiB)
      medium = ["g6.4xlarge", "g5.4xlarge"] # 1x 24 GB GPU (L4 / A10G), 16 vCPU, 64 GiB
      large  = ["g6e.xlarge"]               # 1x 48 GB L40S, 4 vCPU, 32 GiB
      xlarge = ["g6e.12xlarge"]             # 4x 48 GB L40S, 48 vCPU, 384 GiB
    }
  }

  ami_type = {
    cpu = "AL2023_ARM_64_STANDARD"
    gpu = "AL2023_x86_64_NVIDIA" # NVIDIA driver and container toolkit preinstalled
  }

  default_disk_size_gb = {
    cpu = 50
    gpu = 200 # inference images and model weights are large
  }

  node_group_instance_types = {
    for name, ng in var.node_groups : name => (
      ng.capacity_type == "SPOT"
      ? local.instance_size_map[ng.type][ng.size]
      : [local.instance_size_map[ng.type][ng.size][0]]
    )
  }

  # per_az groups become one managed node group per subnet (one per availability zone), keyed <name>-az<n>;
  # min/max/desired and schedule sizes then apply to each zone's group. Other groups span every subnet.
  node_group_instances = merge([
    for name, ng in var.node_groups : (
      ng.per_az
      ? { for i, subnet_id in var.subnet_ids : "${name}-az${i + 1}" => merge(ng, { group = name, subnet_ids = [subnet_id] }) }
      : { (name) = merge(ng, { group = name, subnet_ids = var.subnet_ids }) }
    )
  ]...)

  scheduled_node_groups = { for key, ng in local.node_group_instances : key => ng if ng.schedule != null }
}

resource "aws_launch_template" "node" {
  for_each = var.node_groups

  name_prefix            = "${substr(local.cluster_name, 0, 40)}-${each.key}-"
  description            = "EKS ${local.cluster_name} node group ${each.key} (${each.value.type}/${each.value.size})"
  update_default_version = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1          # pods cannot reach node IMDS credentials; use Pod Identity instead
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = coalesce(each.value.disk_size_gb, local.default_disk_size_gb[each.value.type])
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags          = merge(local.default_tags, { Name = "${local.cluster_name}-${each.key}" })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(local.default_tags, { Name = "${local.cluster_name}-${each.key}" })
  }

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-${each.key}" })
}

resource "aws_eks_node_group" "this" {
  for_each = local.node_group_instances

  cluster_name           = aws_eks_cluster.this.name
  node_group_name_prefix = "${each.key}-"
  node_role_arn          = aws_iam_role.node.arn
  subnet_ids             = each.value.subnet_ids
  version                = var.kubernetes_version
  ami_type               = local.ami_type[each.value.type]
  release_version        = var.ami_release_versions[each.value.type]
  capacity_type          = each.value.capacity_type
  instance_types         = local.node_group_instance_types[each.value.group]

  scaling_config {
    min_size     = each.value.min
    max_size     = each.value.max
    desired_size = each.value.desired
  }

  update_config {
    max_unavailable = 1
  }

  launch_template {
    id      = aws_launch_template.node[each.value.group].id
    version = aws_launch_template.node[each.value.group].latest_version
  }

  labels = merge(
    each.value.labels,
    {
      "node-role" = each.value.group
      "node-type" = each.value.type
      "node-size" = each.value.size
    }
  )

  dynamic "taint" {
    for_each = each.value.type == "gpu" ? [1] : []

    content {
      key    = "nvidia.com/gpu"
      value  = "true"
      effect = "NO_SCHEDULE"
    }
  }

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-${each.key}" })

  lifecycle {
    create_before_destroy = true
    # After creation, desired size is owned by schedules / autoscalers / manual scaling, not Terraform.
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [
    aws_iam_role_policy_attachment.node,
    aws_eks_addon.before_compute,
  ]
}

resource "aws_autoscaling_schedule" "scale_up" {
  for_each = local.scheduled_node_groups

  scheduled_action_name  = "${local.cluster_name}-${each.key}-scale-up"
  autoscaling_group_name = aws_eks_node_group.this[each.key].resources[0].autoscaling_groups[0].name
  recurrence             = each.value.schedule.scale_up.cron
  time_zone              = each.value.schedule.timezone
  min_size               = each.value.min
  max_size               = each.value.max
  desired_capacity       = each.value.schedule.scale_up.desired
}

resource "aws_autoscaling_schedule" "scale_down" {
  for_each = local.scheduled_node_groups

  scheduled_action_name  = "${local.cluster_name}-${each.key}-scale-down"
  autoscaling_group_name = aws_eks_node_group.this[each.key].resources[0].autoscaling_groups[0].name
  recurrence             = each.value.schedule.scale_down.cron
  time_zone              = each.value.schedule.timezone
  min_size               = each.value.min
  max_size               = each.value.max
  desired_capacity       = each.value.schedule.scale_down.desired
}
