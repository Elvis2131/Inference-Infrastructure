.PHONY: init fmt fmt-check validate lint docs docs-check security test-unit test-bdd test-scripts test-k8s test

# Reusable modules (no backend, no committed lock file) and root stacks (committed lock file).
MODULES := modules/network modules/eks modules/bastion modules/model-access
ROOTS := account environments/dev
K8S_OVERLAYS := dev prod
SECURITY_SEVERITY ?= MEDIUM,HIGH,CRITICAL

# Root stacks must use the providers recorded in their committed lock file.
init:
	@for m in $(MODULES); do \
		terraform -chdir=$$m init -backend=false -input=false || exit 1; \
	done
	@for r in $(ROOTS); do \
		terraform -chdir=$$r init -backend=false -input=false -lockfile=readonly || exit 1; \
	done

fmt:
	terraform fmt -recursive

fmt-check:
	terraform fmt -check -recursive

validate:
	@for d in $(MODULES) $(ROOTS); do \
		terraform -chdir=$$d validate || exit 1; \
	done

lint:
	@for d in $(MODULES) $(ROOTS); do \
		tflint --chdir=$$d --config=$(CURDIR)/.tflint.hcl || exit 1; \
	done

# terraform-docs versions differ in how they write line breaks in tables; normalise to <br/> so READMEs do not churn.
# --lockfile=false keeps the provider version (from untracked module lock files) out of the READMEs.
docs:
	@for d in $(MODULES) account; do \
		terraform-docs markdown table --lockfile=false --output-file README.md --output-mode inject $$d || exit 1; \
		sed -i.bak '/^| <a name="/s#<br>#<br/>#g' $$d/README.md && rm -f $$d/README.md.bak; \
	done

docs-check: docs
	@git diff --exit-code -- $(addsuffix /README.md,$(MODULES) account) || \
		{ echo "Module docs are out of date: run 'make docs' and commit the result." >&2; exit 1; }

security:
	trivy fs --config trivy.yaml --scanners misconfig,secret --severity $(SECURITY_SEVERITY) --exit-code 1 .
	checkov -d . --config-file .checkov.yml

test-unit:
	@for m in $(MODULES); do \
		terraform -chdir=$$m test || exit 1; \
	done

test-bdd:
	@for m in modules/network modules/eks; do \
		python3 $$m/tests/bdd/run_bdd.py || exit 1; \
	done

test-scripts:
	modules/bastion/tests/test_user_data.sh
	@if command -v shellcheck >/dev/null; then \
		shellcheck k8s/deploy.sh k8s/upload-model.sh account/create-state-bucket.sh; \
	elif [ "$$CI" = "true" ]; then \
		echo "shellcheck is required in CI" >&2; exit 1; \
	else \
		echo "scripts: shellcheck not installed, not linted"; \
	fi

# Render every overlay and schema-validate it with kubeconform (required in CI; skipped locally if missing).
test-k8s:
	@for o in $(K8S_OVERLAYS); do \
		echo "--- overlay: $$o"; \
		if command -v kubeconform >/dev/null; then \
			k8s/deploy.sh $$o --render | kubeconform -strict -summary - || exit 1; \
		elif [ "$$CI" = "true" ]; then \
			echo "kubeconform is required in CI" >&2; exit 1; \
		else \
			k8s/deploy.sh $$o --render >/dev/null && echo "rendered; kubeconform not installed, schema not validated" || exit 1; \
		fi; \
	done

test: fmt-check init validate lint security test-unit test-bdd test-scripts test-k8s
