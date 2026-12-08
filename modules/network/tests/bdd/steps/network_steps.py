import json
import re
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

STEP_REGISTRY: list[tuple[re.Pattern[str], Callable]] = []


def step(pattern: str) -> Callable:
    compiled = re.compile(f"^{pattern}$")

    def decorator(fn: Callable) -> Callable:
        STEP_REGISTRY.append((compiled, fn))
        return fn

    return decorator


@dataclass
class ScenarioContext:
    module_dir: Path
    variables: dict = field(default_factory=dict)
    region: str = "us-east-1"
    zones: list[str] = field(default_factory=lambda: ["us-east-1a", "us-east-1b", "us-east-1c"])
    command: str = "plan"
    assertions: list[tuple[str, str]] = field(default_factory=list)
    expect_failures: list[str] = field(default_factory=list)

    def execute_terraform_test(self) -> None:
        if not self.assertions and not self.expect_failures:
            raise AssertionError("Scenario produced no assertions or expected failures.")

        var_lines = [f"    {k} = {json.dumps(v)}" for k, v in self.variables.items()]
        assert_blocks = [
            f'  assert {{\n    condition     = {cond}\n    error_message = {json.dumps(msg)}\n  }}'
            for cond, msg in self.assertions
        ]
        failure_block = ""
        if self.expect_failures:
            items = ", ".join(self.expect_failures)
            failure_block = f"\n  expect_failures = [{items}]\n"

        tftest_content = f"""mock_provider "aws" {{
  override_data {{
    target = data.aws_region.current
    values = {{
      region = {json.dumps(self.region)}
    }}
  }}

  override_data {{
    target = data.aws_availability_zones.available
    values = {{
      names = {json.dumps(self.zones)}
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
            test_file = tmp_path / "bdd.tftest.hcl"
            test_file.write_text(tftest_content, encoding="utf-8")
            rel_test_dir = tmp_path.relative_to(self.module_dir)
            result = subprocess.run(
                ["terraform", "test", f"-test-directory={rel_test_dir}"],
                cwd=self.module_dir,
                capture_output=True,
                text=True,
                check=False,
            )
            if result.returncode != 0:
                raise AssertionError(
                    f"terraform test failed:\n{result.stdout}\n{result.stderr}"
                )


@step(r'a network configuration for project "([^"]+)" with (\d+) estimated resources')
def given_project_with_resources(ctx: ScenarioContext, project: str, est: str) -> None:
    ctx.variables["project"] = project
    ctx.variables["estimated_resources"] = int(est)


@step(r'a network configuration for project "([^"]+)" with NAT gateways disabled and endpoints "([^"]*)"')
def given_isolated(ctx: ScenarioContext, project: str, endpoints_csv: str) -> None:
    ctx.variables["project"] = project
    ctx.variables["enable_nat_gateway"] = False
    ctx.variables["enable_default_vpc_endpoints"] = False
    ctx.variables["vpc_endpoints"] = [e.strip() for e in endpoints_csv.split(",") if e.strip()]


@step(r'a network configuration for project "([^"]+)" with availability zones "([^"]+)" and "([^"]+)"')
def given_project_azs(ctx: ScenarioContext, project: str, az1: str, az2: str) -> None:
    ctx.variables["project"] = project
    ctx.variables["availability_zones"] = [az1, az2]


@step(r'a network configuration for project "([^"]+)" with VPC CIDR "([^"]+)"')
def given_project_vpc_cidr(ctx: ScenarioContext, project: str, vpc_cidr: str) -> None:
    ctx.variables["project"] = project
    ctx.variables["vpc_cidr"] = vpc_cidr


@step(r'(\d+) public subnets and (\d+) private subnets')
def given_subnet_counts(ctx: ScenarioContext, pub_n: str, priv_n: str) -> None:
    ctx.variables["public_subnet_count"] = int(pub_n)
    ctx.variables["private_subnet_count"] = int(priv_n)


@step(r'default endpoints disabled with enabled endpoints "([^"]*)"')
def given_disabled_defaults_with_endpoints(ctx: ScenarioContext, endpoints_csv: str) -> None:
    ctx.variables["enable_default_vpc_endpoints"] = False
    ctx.variables["vpc_endpoints"] = [e.strip() for e in endpoints_csv.split(",") if e.strip()]


@step(r'enabled endpoints "([^"]*)"')
def given_enabled_endpoints(ctx: ScenarioContext, endpoints_csv: str) -> None:
    ctx.variables["vpc_endpoints"] = [e.strip() for e in endpoints_csv.split(",") if e.strip()]


@step(r'additional tag "([^"]+)" set to "([^"]+)"')
def given_additional_tag(ctx: ScenarioContext, key: str, value: str) -> None:
    tags = ctx.variables.setdefault("additional_tags", [])
    tags.append({key: value})


@step(r'explicit public CIDRs "([^"]+)" and private CIDRs "([^"]+)"')
def given_explicit_cidrs(ctx: ScenarioContext, pub_csv: str, priv_csv: str) -> None:
    ctx.variables["public_subnet_cidrs"] = [c.strip() for c in pub_csv.split(",") if c.strip()]
    ctx.variables["private_subnet_cidrs"] = [c.strip() for c in priv_csv.split(",") if c.strip()]


@step(r'the Terraform configuration is planned in region "([^"]+)" across zones "([^"]+)" and "([^"]+)"')
def when_planned(ctx: ScenarioContext, region: str, az1: str, az2: str) -> None:
    ctx.region = region
    ctx.zones = [az1, az2, f"{region}c"]
    ctx.command = "plan"


@step(r'the Terraform configuration is applied with mocks in region "([^"]+)"')
def when_applied_region(ctx: ScenarioContext, region: str) -> None:
    ctx.region = region
    ctx.zones = [f"{region}a", f"{region}b", f"{region}c"]
    ctx.command = "apply"


@step(r'the VPC should have CIDR "([^"]+)" with DNS support and DNS hostnames enabled')
def then_vpc_cidr_and_dns(ctx: ScenarioContext, cidr: str) -> None:
    ctx.assertions.append((
        f'aws_vpc.this.cidr_block == "{cidr}" && aws_vpc.this.enable_dns_support && aws_vpc.this.enable_dns_hostnames',
        f"VPC must use CIDR {cidr} and enable DNS support/hostnames.",
    ))


@step(r'(\d+) public subnets and (\d+) private subnets should exist across (\d+) availability zones')
def then_subnet_counts(ctx: ScenarioContext, pub_n: str, priv_n: str, az_n: str) -> None:
    ctx.assertions.append((
        f"length(aws_subnet.public) == {pub_n} && length(aws_subnet.private) == {priv_n}",
        f"Expected {pub_n} public and {priv_n} private subnets.",
    ))
    ctx.assertions.append((
        f"length(toset(concat(aws_subnet.public[*].availability_zone, aws_subnet.private[*].availability_zone))) == {az_n}",
        f"Expected subnets to span {az_n} distinct availability zones.",
    ))


@step(r'public and private subnets should carry EKS load balancer discovery tags')
def then_eks_lb_tags(ctx: ScenarioContext) -> None:
    ctx.assertions.append((
        'alltrue([for s in aws_subnet.public : s.tags["kubernetes.io/role/elb"] == "1"]) && alltrue([for s in aws_subnet.private : s.tags["kubernetes.io/role/internal-elb"] == "1"])',
        "Public and private subnets must carry EKS load balancer discovery tags.",
    ))


@step(r'an S3 Gateway endpoint should be attached to all (\d+) private route tables')
def then_s3_gateway_attached(ctx: ScenarioContext, rt_count: str) -> None:
    ctx.assertions.append((
        f'aws_vpc_endpoint.s3_gateway[0].vpc_endpoint_type == "Gateway" && length(aws_vpc_endpoint.s3_gateway[0].route_table_ids) == {rt_count}',
        f"S3 Gateway VPC endpoint must attach to all {rt_count} private route tables.",
    ))


@step(r'Interface endpoints with private DNS should exist for "([^"]+)"')
def then_interface_endpoints(ctx: ScenarioContext, services_csv: str) -> None:
    services = [s.strip() for s in services_csv.split(",") if s.strip()]
    services_hcl = json.dumps(services)
    ctx.assertions.append((
        f"toset(keys(aws_vpc_endpoint.interface)) == toset({services_hcl})",
        f"Expected interface endpoints for {services}.",
    ))
    ctx.assertions.append((
        'alltrue([for ep in values(aws_vpc_endpoint.interface) : ep.vpc_endpoint_type == "Interface" && ep.private_dns_enabled == true])',
        "All interface endpoints must use Interface type with private DNS enabled.",
    ))


@step(r'the endpoint security group should allow TCP port 443 from the VPC CIDR')
def then_endpoint_sg(ctx: ScenarioContext) -> None:
    ctx.assertions.append((
        'aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].from_port == 443 && aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].to_port == 443 && aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].ip_protocol == "tcp" && aws_vpc_security_group_ingress_rule.vpc_endpoints_https[0].cidr_ipv4 == aws_vpc.this.cidr_block',
        "Endpoint security group must allow TCP 443 from the VPC CIDR.",
    ))


@step(r'(\d+) NAT gateways should be provisioned')
def then_nat_count(ctx: ScenarioContext, count: str) -> None:
    ctx.assertions.append((
        f"length(aws_nat_gateway.this) == {count}",
        f"Expected {count} NAT gateways.",
    ))


@step(r'(\d+) VPC endpoints should be provisioned')
def then_zero_endpoints(ctx: ScenarioContext, count: str) -> None:
    ctx.assertions.append((
        f"length(aws_vpc_endpoint.s3_gateway) + length(aws_vpc_endpoint.interface) == {count}",
        f"Expected {count} total VPC endpoints.",
    ))


@step(r'the VPC should carry central tag "([^"]+)" as "([^"]+)" and "([^"]+)" as "([^"]+)"')
def then_vpc_tags(ctx: ScenarioContext, k1: str, v1: str, k2: str, v2: str) -> None:
    ctx.assertions.append((
        f'aws_vpc.this.tags["{k1}"] == "{v1}" && aws_vpc.this.tags["{k2}"] == "{v2}"',
        f"VPC must carry tags {k1}={v1} and {k2}={v2}.",
    ))


@step(r'planning should fail validation on variable "([^"]+)"')
def then_expect_var_failure(ctx: ScenarioContext, var_name: str) -> None:
    ctx.expect_failures.append(f"var.{var_name}")


@step(r'planning should fail validation on resource "([^"]+)"')
def then_expect_resource_failure(ctx: ScenarioContext, resource_addr: str) -> None:
    ctx.expect_failures.append(resource_addr)
