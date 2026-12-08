#!/usr/bin/env bash
# Tests for templates/bastion_user_data.sh.tftpl.
#
# 1. Renders the template with Terraform's templatefile() (same as the module does).
# 2. Static checks: bash -n and shellcheck (shellcheck is required when CI=true).
# 3. Runs the rendered script against stubbed curl/aws/tar/sha256sum with all absolute
#    paths redirected into a temp directory, and asserts on behaviour:
#      - success path installs kubectl + helm, writes kubeconfig and profile
#      - the three bootstrap steps run in parallel
#      - a failed download or checksum fails the bootstrap and names the failed step
#
# Usage: modules/eks/tests/bastion/test_user_data.sh   (requires terraform; module need not be initialised)
set -euo pipefail

MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STUB_DELAY=1 # seconds each stubbed network call takes

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
ok() { echo "  PASS: $1"; pass=$((pass + 1)); }
ko() { echo "  FAIL: $1" >&2; fail=$((fail + 1)); }
check() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }

# --------------------------------------------------------------------------- render
render() {
  echo 'templatefile("templates/bastion_user_data.sh.tftpl", {cluster_name = "inference-test", region = "eu-north-1", kubernetes_version = "1.37", helm_version = "v4.3.3"})' |
    terraform -chdir="$MODULE_DIR" console |
    sed -e '1{/^<<EOT$/d;}' -e '${/^EOT$/d;}'
}

echo "Rendering bastion user data template"
render >"$WORK/user_data.sh"
check "template renders a bash script" 'head -1 "$WORK/user_data.sh" | grep -q "^#!/bin/bash"'
check "template variables are substituted" 'grep -q "^CLUSTER_NAME=\"inference-test\"" "$WORK/user_data.sh" && ! grep -q "\${cluster_name}" "$WORK/user_data.sh"'

# --------------------------------------------------------------------------- static checks
echo "Static checks"
check "bash -n syntax check" 'bash -n "$WORK/user_data.sh"'
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck (severity warning)" 'shellcheck --shell=bash --severity=warning "$WORK/user_data.sh"'
elif [ "${CI:-}" = "true" ]; then
  ko "shellcheck is required in CI but was not found"
else
  echo "  SKIP: shellcheck not installed"
fi

# --------------------------------------------------------------------------- behavioural harness
# Each scenario gets a fresh fake root and stub bin dir. Stubs log their invocations.
make_sandbox() {
  local sb="$1"
  mkdir -p "$sb/bin" "$sb/root/usr/local/bin" "$sb/root/etc/profile.d" "$sb/root/var/log" \
    "$sb/root/root" "$sb/root/home/ec2-user"

  cat >"$sb/bin/curl" <<'EOF'
#!/usr/bin/env bash
sleep "${STUB_DELAY:-1}"
out="" url=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; *) url="$1"; shift ;; esac; done
echo "$url" >>"$SANDBOX/calls.log"
if [ -n "${FAIL_URL_MATCH:-}" ] && [[ "$url" == *"$FAIL_URL_MATCH"* ]]; then exit 22; fi
case "$url" in
  *stable-*.txt) printf 'v1.37.3' ;;
  *.sha256) echo "0000000000000000000000000000000000000000000000000000000000000000" ;;
  *) [ -n "$out" ] && echo "payload for $url" >"$out" ;;
esac
EOF

  cat >"$sb/bin/aws" <<'EOF'
#!/usr/bin/env bash
sleep "${STUB_DELAY:-1}"
echo "aws $*" >>"$SANDBOX/calls.log"
while [ $# -gt 0 ]; do [ "$1" = "--kubeconfig" ] && echo "apiVersion: v1" >"$2"; shift; done
EOF

  cat >"$sb/bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null 2>&1 || true
echo "sha256sum $*" >>"$SANDBOX/calls.log"
[ -n "${FAIL_CHECKSUM:-}" ] && { echo "sha256sum: WARNING: 1 computed checksum did NOT match" >&2; exit 1; }
exit 0
EOF

  cat >"$sb/bin/tar" <<'EOF'
#!/usr/bin/env bash
mkdir -p linux-arm64 && echo "helm binary" >linux-arm64/helm
EOF

  # Portable `mktemp -d -p DIR` (BSD mktemp on macOS has no -p).
  cat >"$sb/bin/mktemp" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-d" ] && [ "${2:-}" = "-p" ]; then exec /usr/bin/mktemp -d "$3/tmp.XXXXXX"; fi
exec /usr/bin/mktemp "$@"
EOF

  # Installed binaries are stubbed too, since the script calls them in its completion message.
  printf '#!/usr/bin/env bash\necho "Client Version: v1.37.3"\n' >"$sb/bin/kubectl"
  printf '#!/usr/bin/env bash\necho "v4.3.3"\n' >"$sb/bin/helm"
  # Ownership calls are recorded instead of executed (the sandbox is not run as root; GNU/BSD stat differ).
  printf '#!/usr/bin/env bash\necho "1000:1000"\n' >"$sb/bin/stat"
  printf '#!/usr/bin/env bash\necho "chown $*" >>"$SANDBOX/calls.log"\n' >"$sb/bin/chown"
  chmod +x "$sb"/bin/*

  sed -e "s#/usr/local/bin/#$sb/root/usr/local/bin/#g" \
    -e "s#/etc/#$sb/root/etc/#g" \
    -e "s#/var/log/#$sb/root/var/log/#g" \
    -e "s#in /root /home/\\*#in $sb/root/root $sb/root/home/*#" \
    "$WORK/user_data.sh" >"$sb/run.sh"
}

# run_scenario NAME [ENV=VALUE ...] -> sets RC, ELAPSED, SB
run_scenario() {
  local name="$1"
  shift
  SB="$WORK/$name"
  make_sandbox "$SB"
  local start end
  start=$(date +%s)
  set +e
  env PATH="$SB/bin:$PATH" SANDBOX="$SB" STUB_DELAY="$STUB_DELAY" "$@" bash "$SB/run.sh" >"$SB/out.log" 2>&1
  RC=$?
  set -e
  end=$(date +%s)
  ELAPSED=$((end - start))
}

echo "Scenario: successful bootstrap"
run_scenario success
check "exits 0" '[ "$RC" -eq 0 ]'
check "all three steps report ok" '[ "$(grep -cE "^\[(install_kubectl|install_helm|configure_kubeconfig)\] ok$" "$SB/out.log")" -eq 3 ]'
check "kubectl installed" '[ -x "$SB/root/usr/local/bin/kubectl" ]'
check "helm installed" '[ -x "$SB/root/usr/local/bin/helm" ]'
check "kubeconfig written world-readable (0644)" '[ -f "$SB/root/etc/eks/kubeconfig" ] && [ "$(stat -c %a "$SB/root/etc/eks/kubeconfig" 2>/dev/null || stat -f %Lp "$SB/root/etc/eks/kubeconfig")" = "644" ]'
check "kubeconfig linked into /etc/skel for future users (e.g. ssm-user)" '[ "$(readlink "$SB/root/etc/skel/.kube/config")" = "$SB/root/etc/eks/kubeconfig" ]'
check "kubeconfig linked for root and existing users" '[ "$(readlink "$SB/root/root/.kube/config")" = "$SB/root/etc/eks/kubeconfig" ] && [ "$(readlink "$SB/root/home/ec2-user/.kube/config")" = "$SB/root/etc/eks/kubeconfig" ]'
check "linked kubeconfig owned by each home's user" 'grep -q "chown -h 1000:1000 $SB/root/home/ec2-user/.kube $SB/root/home/ec2-user/.kube/config" "$SB/calls.log"'
check "profile exports KUBECONFIG and region" 'grep -q "KUBECONFIG=$SB/root/etc/eks/kubeconfig" "$SB/root/etc/profile.d/eks.sh" && grep -q "AWS_REGION=\"eu-north-1\"" "$SB/root/etc/profile.d/eks.sh"'
check "kubectl uses latest patch of the cluster minor (arm64)" 'grep -q "https://dl.k8s.io/release/stable-1.37.txt" "$SB/calls.log" && grep -q "https://dl.k8s.io/release/v1.37.3/bin/linux/arm64/kubectl$" "$SB/calls.log"'
check "helm uses pinned version (arm64)" 'grep -q "https://get.helm.sh/helm-v4.3.3-linux-arm64.tar.gz$" "$SB/calls.log"'
check "checksums are verified" '[ "$(grep -c "^sha256sum" "$SB/calls.log")" -eq 2 ]'
check "kubeconfig targets the cluster and region" 'grep -q "aws eks update-kubeconfig --name inference-test --region eu-north-1" "$SB/calls.log"'
check "completion message logged" 'grep -q "Bastion bootstrap complete" "$SB/out.log"'
# Sequential would take 6 stub calls (kubectl 3, helm 2, aws 1); parallel is bound by kubectl's 3.
check "steps run in parallel (${ELAPSED}s < $((6 * STUB_DELAY))s sequential)" '[ "$ELAPSED" -lt $((5 * STUB_DELAY)) ]'

echo "Scenario: helm download fails"
run_scenario helm_download_fails FAIL_URL_MATCH=get.helm.sh
check "exits non-zero" '[ "$RC" -ne 0 ]'
check "names the failed step" 'grep -q "^\[install_helm\] FAILED$" "$SB/out.log"'
check "independent steps still complete" 'grep -q "^\[install_kubectl\] ok$" "$SB/out.log" && grep -q "^\[configure_kubeconfig\] ok$" "$SB/out.log"'
check "does not write the profile" '[ ! -f "$SB/root/etc/profile.d/eks.sh" ]'

echo "Scenario: checksum mismatch"
run_scenario checksum_mismatch FAIL_CHECKSUM=1
check "exits non-zero" '[ "$RC" -ne 0 ]'
check "kubectl and helm both fail verification" 'grep -q "^\[install_kubectl\] FAILED$" "$SB/out.log" && grep -q "^\[install_helm\] FAILED$" "$SB/out.log"'
check "unverified binaries are not installed" '[ ! -e "$SB/root/usr/local/bin/kubectl" ] && [ ! -e "$SB/root/usr/local/bin/helm" ]'

echo
echo "Bastion user data tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
