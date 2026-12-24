.PHONY: help test lint test-unit test-docker format format-check
.DEFAULT_GOAL := help

# Colors for output
RED := \033[31m
GREEN := \033[32m
YELLOW := \033[33m
BLUE := \033[34m
RESET := \033[0m

help: ## Show this help message
	@echo "$(BLUE)Wayhome - SSH, WireGuard and firewall for a gateway at home$(RESET)"
	@echo ""
	@echo "$(GREEN)Available targets:$(RESET)"
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ { \
		printf "  $(YELLOW)%-15s$(RESET) %s\n", $$1, $$2 \
	}' $(MAKEFILE_LIST)

test: ## Run lint and unit tests
	@echo "$(BLUE)Running tests...$(RESET)"
	@$(MAKE) lint test-unit

lint: ## Check the scripts, and www/ against the docs
	@echo "$(BLUE)Linting scripts...$(RESET)"
	@find . -name "*.sh" -not -path "./tests/bats-core/*" -not -path "./todos/*" -exec shellcheck {} +
	@./tests/lint-counters.sh setup.sh scripts/*.sh
	@./tests/lint-old-name.sh
	@./tests/lint-www.sh

test-unit: ## Run BATS unit tests
	@echo "$(BLUE)Running BATS unit tests...$(RESET)"
	@if [ -x "tests/bats-core/bin/bats" ]; then \
		./tests/bats-core/bin/bats tests/unit/*.bats; \
	else \
		echo "$(RED)BATS-core not found. Run 'git submodule update --init' first$(RESET)"; \
		exit 1; \
	fi

test-docker: ## Run the real setup in Docker containers and check the result
	@./tests/docker/run.sh

format: ## Format shell scripts and fix common issues
	@echo "$(BLUE)Formatting shell scripts...$(RESET)"
	@echo "$(YELLOW)→ Checking script permissions$(RESET)"
	@find scripts/ -name "*.sh" -exec chmod +x {} \;
	@echo "$(YELLOW)→ Removing trailing whitespace$(RESET)"
	@find setup.sh scripts/ tests/docker/ -name "*.sh" -exec sed -i.bak 's/[[:space:]]*$$//' {} \; -exec rm {}.bak \;
	@echo "$(YELLOW)→ Ensuring files end with newline$(RESET)"
	@find setup.sh scripts/ tests/docker/ -name "*.sh" -exec sh -c 'tail -c1 "$$0" | read -r _ || echo >> "$$0"' {} \;
	@echo "$(GREEN)Code formatting complete$(RESET)"

format-check: ## Check if code needs formatting
	@echo "$(BLUE)Checking code formatting...$(RESET)"
	@scripts_need_formatting=0; \
	for file in $$(find setup.sh scripts/ tests/docker/ -name "*.sh" 2>/dev/null); do \
		if [ -f "$$file" ]; then \
			if grep -q '[[:space:]]$$' "$$file" || ! tail -c1 "$$file" | read -r _; then \
				echo "  $(YELLOW)⚠$(RESET) $$file needs formatting"; \
				scripts_need_formatting=1; \
			fi; \
		fi; \
	done; \
	if [ $$scripts_need_formatting -eq 0 ]; then \
		echo "$(GREEN)✓ All scripts are properly formatted$(RESET)"; \
	else \
		echo "$(YELLOW)Run 'make format' to fix formatting issues$(RESET)"; \
		exit 1; \
	fi
