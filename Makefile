SHELL := /usr/bin/env bash
SCRIPTS := $(shell find scripts lib -name '*.sh')

.PHONY: help lint test check

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-8s %s\n", $$1, $$2}'

lint: ## Run shellcheck on all scripts
	shellcheck -x $(SCRIPTS)

test: ## Run bats test suite
	bats tests/

check: lint test ## Lint and test
