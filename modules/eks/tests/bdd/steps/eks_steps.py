import json
import re
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

STEP_REGISTRY: list[tuple[re.Pattern[str], Callable]] = []

ADMIN_POLICY = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"


def step(pattern: str) -> Callable:
    compiled = re.compile(f"^{pattern}$")

    def decorator(fn: Callable) -> Callable:
        STEP_REGISTRY.append((compiled, fn))
        return fn

    return decorator


def hcl(value) -> str:
    """Render a Python value as an HCL expression (JSON is valid HCL for these shapes)."""
    return json.dumps(value)


@dataclass
class ScenarioContext:
    module_dir: Path
    variables: dict = field(
        default_factory=lambda: {
            "vpc_id": "vpc-0123456789abcdef0",
            "subnet_ids": ["subnet-0123456789abcdef0", "subnet-0fedcba9876543210"],
        }
    )
    node_groups: dict = field(default_factory=dict)
    region: str = "eu-north-1"
    account_id: str = "123456789012"
    command: str = "plan"
    assertions: list[tuple[str, str]] = field(default_factory=list)
    expect_failures: list[str] = field(default_factory=list)

    def execute_terraform_test(self) -> None:
        if not self.assertions and not self.expect_failures:
            raise AssertionError("Scenario produced no assertions or expected failures.")

        variables = dict(self.variables)
        if self.node_groups:
            variables["node_groups"] = self.node_groups

        var_lines = [f"    {k} = {hcl(v)}" for k, v in variables.items()]
        assert_blocks = [
            f"  assert {{\n    condition     = {cond}\n    error_message = {json.dumps(msg)}\n  }}"
            for cond, msg in self.assertions
        ]
        failure_block = ""
        if self.expect_failures:
            failure_block = f"\n  expect_failures = [{', '.join(self.expect_failures)}]\n"

        tftest_content = f"""mock_provider "aws" {{
  override_data {{
    target = data.aws_region.current
    values = {{
      region = {json.dumps(self.region)}
    }}
  }}

  override_data {{
    target = data.aws_caller_identity.current
    values = {{
      account_id = {json.dumps(self.account_id)}
    }}
  }}

  override_data {{
    target = data.aws_partition.current
    values = {{
      partition = "aws"
    }}
  }}

  mock_data "aws_iam_policy_document" {{
    defaults = {{
      json = "{{\\"Version\\":\\"2012-10-17\\",\\"Statement\\":[]}}"
    }}
  }}

  mock_data "aws_ssm_parameter" {{
    defaults = {{
      value = "ami-0123456789abcdef0"
    }}
  }}
}}

run "bdd_scenario" {{
  command = {self.command}

  variables {{
{chr(10).join(var_lines)}
  }}
{chr(10).join(assert_blocks)}{failure_block}
}}
"""
        with tempfile.TemporaryDirectory(dir=self.module_dir / "tests", prefix=".bdd_tmp_") as tmpdir:
            tmp_path = Path(tmpdir)
            (tmp_path / "bdd.tftest.hcl").write_text(tftest_content, encoding="utf-8")
            rel_test_dir = tmp_path.relative_to(self.module_dir)
            result = subprocess.run(
                ["terraform", "test", f"-test-directory={rel_test_dir}"],
                cwd=self.module_dir,
                capture_output=True,
                text=True,
                check=False,
            )
            if result.returncode != 0:
                raise AssertionError(f"terraform test failed:\n{result.stdout}\n{result.stderr}")


# --------------------------------------------------------------------------- Given


@step(r'an EKS cluster for project "([^"]+)" on Kubernetes "([^"]+)"')
def given_cluster(ctx: ScenarioContext, project: str, version: str) -> None:
    ctx.variables["project"] = project
    ctx.variables["kubernetes_version"] = version


@step(r'an? (ON_DEMAND|SPOT) (cpu|gpu) node group "([^"]+)" of size "([^"]+)" scaling (\d+)\.\.(\d+) with (\d+) desired')
def given_node_group(
    ctx: ScenarioContext, capacity: str, ng_type: str, name: str, size: str, mn: str, mx: str, desired: str
) -> None:
    ctx.node_groups[name] = {
        "type": ng_type,
        "size": size,
        "capacity_type": capacity,
        "min": int(mn),
        "max": int(mx),
        "desired": int(desired),
    }


@step(r'node group "([^"]+)" scales to (\d+) at "([^"]+)" and to (\d+) at "([^"]+)" in timezone "([^"]+)"')
def given_schedule(
    ctx: ScenarioContext, name: str, up: str, up_cron: str, down: str, down_cron: str, tz: str
) -> None:
    ctx.node_groups[name]["schedule"] = {
        "timezone": tz,
        "scale_up": {"cron": up_cron, "desired": int(up)},
        "scale_down": {"cron": down_cron, "desired": int(down)},
    }


@step(r"the bastion host is disabled")
def given_bastion_disabled(ctx: ScenarioContext) -> None:
    ctx.variables["enable_bastion_host"] = False


@step(r'admin principals "([^"]*)"')
def given_admins(ctx: ScenarioContext, csv: str) -> None:
    ctx.variables["admin_principal_arns"] = [a.strip() for a in csv.split(",") if a.strip()]


# --------------------------------------------------------------------------- When


@step(r"the EKS configuration is planned")
def when_planned(ctx: ScenarioContext) -> None:
    ctx.command = "plan"


# --------------------------------------------------------------------------- Then


@step(r"the Kubernetes API endpoint should be private only with secrets encrypted by KMS")
def then_private_endpoint(ctx: ScenarioContext) -> None:
    ctx.assertions.append(
        (
            "aws_eks_cluster.this.vpc_config[0].endpoint_private_access && !aws_eks_cluster.this.vpc_config[0].endpoint_public_access "
            '&& aws_eks_cluster.this.encryption_config[0].resources == toset(["secrets"]) && aws_kms_key.this.enable_key_rotation',
            "Cluster endpoint must be private only, with KMS secrets encryption and key rotation.",
        )
    )


@step(r'node group "([^"]+)" should use instance types "([^"]+)" with AMI "([^"]+)"')
def then_instance_types(ctx: ScenarioContext, name: str, types_csv: str, ami: str) -> None:
    types = [t.strip() for t in types_csv.split(",")]
    ctx.assertions.append(
        (
            f'aws_eks_node_group.this["{name}"].instance_types == tolist({hcl(types)}) && aws_eks_node_group.this["{name}"].ami_type == "{ami}"',
            f"Node group {name} must use {types} on {ami}.",
        )
    )


@step(r'node group "([^"]+)" should be tainted "nvidia.com/gpu=true:NoSchedule"')
def then_gpu_taint(ctx: ScenarioContext, name: str) -> None:
    ctx.assertions.append(
        (
            f'anytrue([for t in aws_eks_node_group.this["{name}"].taint : t.key == "nvidia.com/gpu" && t.value == "true" && t.effect == "NO_SCHEDULE"])',
            f"Node group {name} must carry the GPU taint.",
        )
    )


@step(r'node group "([^"]+)" should be scheduled up to (\d+) at "([^"]+)" and down to (\d+) at "([^"]+)" in "([^"]+)"')
def then_schedule(ctx: ScenarioContext, name: str, up: str, up_cron: str, down: str, down_cron: str, tz: str) -> None:
    ctx.assertions.append(
        (
            f'aws_autoscaling_schedule.scale_up["{name}"].recurrence == "{up_cron}" && aws_autoscaling_schedule.scale_up["{name}"].desired_capacity == {up} '
            f'&& aws_autoscaling_schedule.scale_down["{name}"].recurrence == "{down_cron}" && aws_autoscaling_schedule.scale_down["{name}"].desired_capacity == {down} '
            f'&& aws_autoscaling_schedule.scale_up["{name}"].time_zone == "{tz}"',
            f"Node group {name} schedule does not match.",
        )
    )


@step(r"a private SSM-only bastion should be the only cluster admin")
def then_bastion_only_admin(ctx: ScenarioContext) -> None:
    ctx.assertions.append(
        (
            "length(aws_instance.bastion) == 1 && aws_instance.bastion[0].associate_public_ip_address == false "
            f'&& length(aws_eks_access_entry.admin) == 0 && aws_eks_access_policy_association.bastion[0].policy_arn == "{ADMIN_POLICY}" '
            "&& aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions == false",
            "Only the bastion instance role may be cluster admin by default.",
        )
    )


@step(r'"([^"]+)" should be a cluster admin and no bastion should exist')
def then_principal_admin(ctx: ScenarioContext, arn: str) -> None:
    ctx.assertions.append(
        (
            f'length(aws_instance.bastion) == 0 && aws_eks_access_policy_association.admin["{arn}"].policy_arn == "{ADMIN_POLICY}"',
            f"{arn} must be cluster admin and no bastion may exist.",
        )
    )


@step(r'public ECR images should be pulled through the "([^"]+)" cache')
def then_pull_through(ctx: ScenarioContext, prefix: str) -> None:
    ctx.assertions.append(
        (
            f'aws_ecr_pull_through_cache_rule.ecr_public[0].upstream_registry_url == "public.ecr.aws" && aws_ecr_pull_through_cache_rule.ecr_public[0].ecr_repository_prefix == "{prefix}" '
            f'&& output.ecr_pull_through_cache_registry == "{ctx.account_id}.dkr.ecr.{ctx.region}.amazonaws.com/{prefix}"',
            "Pull-through cache for public.ecr.aws is missing or misconfigured.",
        )
    )


@step(r"the plan should be rejected for invalid (node_groups|admin_principal_arns)")
def then_rejected(ctx: ScenarioContext, var_name: str) -> None:
    ctx.expect_failures.append(f"var.{var_name}")
