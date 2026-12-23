.PHONY: help setup test clean lint check validate deploy
.DEFAULT_GOAL := help

# Colors for output
RED := \033[31m
GREEN := \033[32m
YELLOW := \033[33m
BLUE := \033[34m
RESET := \033[0m

# Configuration
SCRIPTS_DIR := scripts

help: ## Show this help message
	@echo "$(BLUE)Pi Gateway - Homelab Bootstrap$(RESET)"
	@echo ""
	@echo "$(GREEN)Available targets:$(RESET)"
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ { \
		printf "  $(YELLOW)%-15s$(RESET) %s\n", $$1, $$2 \
	}' $(MAKEFILE_LIST)

check: ## Check system requirements and dependencies
	@echo "$(BLUE)Checking system requirements...$(RESET)"
	@./scripts/check-requirements.sh

validate: ## Validate configuration files and scripts
	@echo "$(BLUE)Validating configuration and scripts...$(RESET)"
	@find $(SCRIPTS_DIR) -name "*.sh" -exec shellcheck {} +
	@echo "$(GREEN)Validation complete$(RESET)"

setup: check ## Run the main setup script (must be run on target Pi)
	@echo "$(BLUE)Starting Pi Gateway setup...$(RESET)"
	@sudo ./setup.sh

test: ## Run lint and unit tests
	@echo "$(BLUE)Running tests...$(RESET)"
	@$(MAKE) lint test-unit

lint: ## Check script formatting and best practices
	@echo "$(BLUE)Linting scripts...$(RESET)"
	@find . -name "*.sh" -not -path "./tests/bats-core/*" -not -path "./todos/*" -exec shellcheck {} +
	@./tests/lint-counters.sh setup.sh scripts/*.sh

clean: ## Clean up temporary files and generated configs
	@echo "$(BLUE)Cleaning up...$(RESET)"
	@find . -name "*.tmp" -delete
	@find . -name "*.temp" -delete
	@find . -name "*.bak" -delete
	@echo "$(GREEN)Cleanup complete$(RESET)"

backup-config: ## Backup existing system configurations before setup
	@echo "$(BLUE)Backing up system configurations...$(RESET)"
	@mkdir -p backups/$(shell date +%Y%m%d_%H%M%S)
	@if [ -f /etc/ssh/sshd_config ]; then cp /etc/ssh/sshd_config backups/$(shell date +%Y%m%d_%H%M%S)/; fi
	@if [ -d /etc/wireguard ]; then cp -r /etc/wireguard backups/$(shell date +%Y%m%d_%H%M%S)/; fi
	@echo "$(GREEN)Backup complete$(RESET)"

status: ## Check status of Pi Gateway services
	@echo "$(BLUE)Checking service status...$(RESET)"
	@systemctl status ssh || true
	@systemctl status wg-quick@wg0 || true

logs: ## Show recent logs from Pi Gateway services
	@echo "$(BLUE)Recent service logs:$(RESET)"
	@echo "$(YELLOW)SSH:$(RESET)"
	@journalctl -u ssh --no-pager -n 20 || true
	@echo "$(YELLOW)WireGuard:$(RESET)"
	@journalctl -u wg-quick@wg0 --no-pager -n 20 || true

vpn-add: ## Add VPN client (usage: make vpn-add CLIENT=name)
	@if [ -z "$(CLIENT)" ]; then echo "$(RED)Usage: make vpn-add CLIENT=client-name$(RESET)"; exit 1; fi
	@sudo ./scripts/vpn-client-manager.sh add $(CLIENT)

vpn-remove: ## Remove VPN client (usage: make vpn-remove CLIENT=name)
	@if [ -z "$(CLIENT)" ]; then echo "$(RED)Usage: make vpn-remove CLIENT=client-name$(RESET)"; exit 1; fi
	@sudo ./scripts/vpn-client-manager.sh remove $(CLIENT)

vpn-list: ## List VPN clients
	@sudo ./scripts/vpn-client-manager.sh list

install-deps: ## Install development dependencies (shellcheck, etc.)
	@echo "$(BLUE)Installing development dependencies...$(RESET)"
	@if command -v apt-get >/dev/null 2>&1; then \
		sudo apt-get update && sudo apt-get install -y shellcheck; \
	elif command -v brew >/dev/null 2>&1; then \
		brew install shellcheck; \
	else \
		echo "$(RED)Package manager not found. Please install shellcheck manually.$(RESET)"; \
	fi

dev-setup: install-deps ## Set up development environment
	@echo "$(GREEN)Development environment ready$(RESET)"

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

test-all: test-unit ## Run all tests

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
