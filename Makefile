SHELL := bash
.SHELLFLAGS := -eu -o pipefail -c

DEPLOYMENT_DIR := $(CURDIR)/dist
PYTHON_VERSION := 3.14
PYTHON_PLATFORM := aarch64-manylinux_2_34

.PHONY: package-python
package-python:
	rm -rf $(DEPLOYMENT_DIR)
	uv export --frozen --no-dev --no-editable --no-emit-project --format requirements.txt | \
		uv pip sync - \
			--target $(DEPLOYMENT_DIR) \
			--python-version $(PYTHON_VERSION) \
			--python-platform $(PYTHON_PLATFORM) \
			--only-binary=:all: \
			--require-hashes
	cp main.py $(DEPLOYMENT_DIR)/

deploy: package-python
	@cd infra && terraform init && terraform apply -auto-approve

destroy:
	@cd infra && terraform init $(TF_INIT_ARGS) && terraform destroy -auto-approve
