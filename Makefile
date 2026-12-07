.PHONY: fmt validate lint docs test-unit test-bdd test

MODULES := modules/network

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

test-unit:
	@for m in $(MODULES); do \
		terraform -chdir=$$m test || exit 1; \
	done

test-bdd:
	python3 modules/network/tests/bdd/run_bdd.py

test: fmt-check validate lint test-unit test-bdd
