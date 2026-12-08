################################################################################
# Container Network Observability (CloudWatch Network Flow Monitor)
#
# Three parts, all created only when enable_network_observability is true:
#   - the aws-network-flow-monitoring-agent add-on: a DaemonSet on every node, GPU nodes included,
#     that reports pod-level TCP flows (bytes, retransmissions, timeouts)
#   - a scope covering this account in this region
#   - a monitor for this cluster's traffic, which feeds the service map, flow table and
#     performance metrics on the cluster's Observability > Network tab in the EKS console
################################################################################

locals {
  network_observability_count = var.enable_network_observability ? 1 : 0
}

resource "aws_iam_role" "network_flow_monitor" {
  count = local.network_observability_count

  name_prefix        = "${substr(local.cluster_name, 0, 24)}-nfm-"
  description        = "Network Flow Monitor agent role for ${local.cluster_name} (EKS Pod Identity)"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume_role.json

  tags = local.default_tags
}

resource "aws_iam_role_policy_attachment" "network_flow_monitor" {
  count = local.network_observability_count

  role       = aws_iam_role.network_flow_monitor[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/CloudWatchNetworkFlowMonitorAgentPublishPolicy"
}

resource "aws_eks_addon" "network_flow_monitor" {
  count = local.network_observability_count

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "aws-network-flow-monitoring-agent"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # Inference runs on the tainted GPU nodes, so the agent must tolerate that taint to see its traffic.
  configuration_values = jsonencode({
    tolerations = [{
      key      = "nvidia.com/gpu"
      operator = "Exists"
      effect   = "NoSchedule"
    }]
  })

  pod_identity_association {
    role_arn        = aws_iam_role.network_flow_monitor[0].arn
    service_account = "aws-network-flow-monitor-agent-service-account"
  }

  tags = local.default_tags

  depends_on = [
    aws_eks_node_group.this,
    aws_eks_addon.before_compute,
    aws_iam_role_policy_attachment.network_flow_monitor,
  ]
}

resource "aws_networkflowmonitor_scope" "this" {
  count = local.network_observability_count

  target {
    region = local.region

    target_identifier {
      target_type = "ACCOUNT"

      target_id {
        account_id = local.account_id
      }
    }
  }

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-nfm" })
}

resource "aws_networkflowmonitor_monitor" "this" {
  count = local.network_observability_count

  monitor_name = "${local.cluster_name}-monitor"
  scope_arn    = aws_networkflowmonitor_scope.this[0].scope_arn

  local_resource {
    type       = "AWS::EKS::Cluster"
    identifier = aws_eks_cluster.this.arn
  }

  # Must be the cluster's own region (as in the AWS EKS setup example).
  remote_resource {
    type       = "AWS::Region"
    identifier = local.region
  }

  tags = merge(local.default_tags, { Name = "${local.cluster_name}-monitor" })
}
