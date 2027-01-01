# efestoai-h100-qwen4 — operational Makefile
# Run `make help` for the list of targets.

SHELL := /bin/bash
.DEFAULT_GOAL := help

# Service port + host bind: single source of truth is the local .env
# (installer-managed EFESTOAI_PORT / EFESTOAI_BIND). Empty result (no .env)
# degrades gracefully to the project defaults below, which match the compose
# `:-` defaults (8000 / 0.0.0.0); CLI/env override still wins (PORT=… make up).
PORT ?= $(shell sed -n "s/^EFESTOAI_PORT=//p" .env 2>/dev/null | head -1)
PORT := $(if $(strip $(PORT)),$(strip $(PORT)),8000)
HOST ?= $(shell sed -n "s/^EFESTOAI_BIND=//p" .env 2>/dev/null | head -1)
HOST := $(if $(strip $(HOST)),$(strip $(HOST)),0.0.0.0)
RUN_ID ?= $(shell date +%Y%m%d-%H%M%S)
RESULTS := benchmarks/results/$(RUN_ID)

.PHONY: help doctor build up down restart logs ps shell \
        models models-check \
        test-engine test-api test-security test-multimodal test-agentic \
        test-installer test-github-workflow test-ci validate \
        benchmark benchmark-status report \
        verify-pins check-installer

help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

doctor: ## Inventory platform and check prerequisites (read-only)
	@./scripts/doctor.sh

build: ## Build the Docker image (pins verified first; OCI metadata from the checkout)
	@./scripts/verify-pins.sh --allow-pending
	docker build \
		--build-arg IMAGE_VERSION="$(or $(IMAGE_VERSION),1.0.1)" \
		--build-arg BUILD_SHA="$$(git rev-parse HEAD 2>/dev/null || echo unknown)" \
		--build-arg BUILD_DATE="$$(date -u +%FT%TZ)" \
		--build-arg TARGET_CPU="$${TARGET_CPU:-x86-64-v3}" \
		--build-arg PERENCE_SHA="$$(git -C upstream/perence rev-parse HEAD 2>/dev/null || echo unknown)" \
		-t "$${EFESTOAI_IMAGE:-xcesco/efestoai-h100-qwen4:runtime}" \
		-t xcesco/efestoai-h100-qwen4:runtime .

up: ## Start the inference service (single container) on $(HOST):$(PORT)
	docker compose up -d
	@echo "Gateway: $${EFESTOAI_PROTOCOL:-http}://$(HOST):$(PORT)/  (API key: cat $${EFESTOAI_SECRETS_DIR:-./secrets}/api-key)"

down: ## Stop the inference service
	docker compose down

restart: ## Restart the inference service (keeps models + API key)
	docker compose restart

logs: ## Follow service logs
	docker compose logs -f

ps: ## Show service status
	docker compose ps

shell: ## Open a shell inside the running container
	docker compose exec efestoai-qwen4 bash

models: ## Download the H8 checkpoint + tokenizer from HF (pinned revision; idempotent)
	@./scripts/download-models.sh

models-check: ## Verify local checkpoint against the pinned revision and sha256 (no download)
	@./scripts/download-models.sh --check

test-engine: ## Run engine self-tests without model (cargo test in the builder stage)
	docker build --target builder -t efestoai-h100-qwen4:builder .
	docker run --rm --runtime=runc efestoai-h100-qwen4:builder \
		bash -c 'cd /src && cargo test --release --locked -p perence-a100 -p qwen4-server 2>&1 | tail -20'

test-api: ## Run API tests through the gateway (models/chat/streaming/tools/images/thinking)
	@./scripts/test-api.sh

test-security: ## Run security validation (auth matrix, secrets handling, read-only rootfs)
	@./scripts/test-security.sh

test-multimodal: ## Run multimodal vision tests (generated test images)
	@./scripts/test-multimodal.sh

test-agentic: ## Run agentic multi-turn tool-calling tests
	@./scripts/test-agentic.sh

test-installer: check-installer ## Run the install.sh automated test suite (mocks + compose gates, no GPU)
	@./tests/installer/run-tests.sh

test-github-workflow: ## Run the GitHub Agentic Workflow protocol tests (mock gh, isolated state)
	@./tests/github-workflow/run-tests.sh

test-ci: check-installer ## Static CI without GPU/service: pins + shellcheck + bash -n + compose config + ghw tests
	@./scripts/ci-static.sh

validate: test-engine test-api test-security test-multimodal test-agentic ## Full validation campaign (engine + api + security + multimodal + agentic)

benchmark: ## Launch a benchmark run in the background (detached, resumable); RUN_ID/CONCURRENCY knobs
	@EFESTOAI_RUN_ID="$(RUN_ID)" ./scripts/run-benchmark.sh

benchmark-status: ## Show status of running/last benchmark campaign
	@./scripts/benchmark-status.sh "$(RESULTS)"

verify-pins: ## Verify the build pins (gitlink/submodule sha, Dockerfile ARGs, base-image digests)
	@./scripts/verify-pins.sh

check-installer: ## Verify installer, manifest and deploy-compose checksums are coherent
	@./scripts/check-installer.sh