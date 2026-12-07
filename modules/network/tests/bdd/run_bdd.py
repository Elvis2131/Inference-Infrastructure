#!/usr/bin/env python3
import sys
from pathlib import Path

BDD_DIR = Path(__file__).resolve().parent
MODULE_DIR = BDD_DIR.parents[1]
sys.path.insert(0, str(BDD_DIR))

from steps.network_steps import STEP_REGISTRY, ScenarioContext  # noqa: E402


def parse_feature(feature_path: Path) -> list[tuple[str, list[str]]]:
    scenarios: list[tuple[str, list[str]]] = []
    current_name: str | None = None
    current_steps: list[str] = []

    for raw_line in feature_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or line.startswith("Feature:"):
            continue
        if line.startswith("Scenario:"):
            if current_name is not None:
                scenarios.append((current_name, current_steps))
            current_name = line.removeprefix("Scenario:").strip()
            current_steps = []
            continue
        for prefix in ("Given ", "When ", "Then ", "And ", "But "):
            if line.startswith(prefix):
                current_steps.append(line.removeprefix(prefix).strip())
                break

    if current_name is not None:
        scenarios.append((current_name, current_steps))
    return scenarios


def match_step(step_text: str):
    for pattern, fn in STEP_REGISTRY:
        match = pattern.match(step_text)
        if match:
            return fn, match.groups()
    raise ValueError(f"Unmatched BDD step: {step_text!r}")


def main() -> int:
    feature_files = sorted((BDD_DIR / "features").glob("*.feature"))
    if not feature_files:
        print("No feature files found.", file=sys.stderr)
        return 1

    passed = 0
    failed = 0

    for feature_file in feature_files:
        print(f"Feature: {feature_file.name}")
        for scenario_name, steps in parse_feature(feature_file):
            ctx = ScenarioContext(module_dir=MODULE_DIR)
            try:
                for step_text in steps:
                    fn, args = match_step(step_text)
                    fn(ctx, *args)
                ctx.execute_terraform_test()
                print(f"  PASS: {scenario_name} ({len(steps)} steps)")
                passed += 1
            except Exception as exc:
                print(f"  FAIL: {scenario_name}\n    {exc}", file=sys.stderr)
                failed += 1

    print(f"\nBDD summary: {passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
