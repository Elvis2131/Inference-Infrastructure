.PHONY: fmt fmt-check validate lint docs security test-unit test-bdd test-scripts test

MODULES := modules/network modules/eks

fmt:
	terraform fmt -recursive

fmt-check:
	terraform fmt -check -recursive

validate:
	@for m in $(MODULES); do \
		terraform -chdir=$$m validate || exit 1; \
	done

lint:
	@for m in $(MODULES); do \
		tflint --chdir=$$m --config=$(CURDIR)/.tflint.hcl || exit 1; \
	done

docs:
	@for m in $(MODULES); do \
		terraform-docs markdown table --output-file README.md --output-mode inject $$m || exit 1; \
	done

security:
	trivy fs --scanners misconfig,secret --severity MEDIUM,HIGH,CRITICAL --exit-code 1 .
	checkov -d . --config-file .checkov.yml

test-unit:
	@for m in $(MODULES); do \
		terraform -chdir=$$m test || exit 1; \
	done

test-bdd:
	@for m in $(MODULES); do \
		python3 $$m/tests/bdd/run_bdd.py || exit 1; \
	done

test-scripts:
	modules/eks/tests/bastion/test_user_data.sh

test: fmt-check validate lint security test-unit test-bdd test-scripts
