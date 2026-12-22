export PATH := $(CURDIR)/.tools:$(PATH)
.DEFAULT_GOAL := help
.PHONY: help tools configure up local check drill traffic open resume test lint down

help: ## Show this list
	@awk -F':.*## ' '/^[a-z]+:.*##/ {printf "  make %-10s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
tools: ## Download kind, kubectl, Helm and Terraform into .tools
	@scripts/tools.sh
configure: ## Put your GitHub repository name into the files
	@scripts/configure.sh
up: ## Create the cluster and install everything (needs a merged release)
	@scripts/up.sh
local: ## Quick version without Argo CD or signature checks
	@scripts/up.sh --local
check: ## Prove that the security and payment rules work
	@scripts/check.sh
drill: ## Destroy the database, restore it, and measure how long it takes
	@scripts/drill.sh
traffic: ## Send made-up payments until you press Ctrl+C
	@scripts/traffic.sh
open: ## Open the dashboard, Prometheus and Argo CD on localhost
	@scripts/open.sh
resume: ## Start again after your computer or codespace was stopped
	@scripts/resume.sh
test: ## Run the unit tests (needs Docker and Python 3)
	@scripts/test.sh
lint: ## Check the chart and Terraform files
	helm lint chart && terraform -chdir=infra fmt -check
down: ## Delete the cluster
	@scripts/down.sh
