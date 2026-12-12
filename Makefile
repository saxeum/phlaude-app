# Local development entry points. The rule the targets enforce: the running app
# is always built from the commit you are on, and `check-fresh` proves it. Use
# these instead of `docker compose up` so the image is rebuilt, not reused.
SHELL := /bin/bash
SHA := $(shell git rev-parse HEAD)
export GIT_COMMIT := $(SHA)

COMPOSE := GIT_COMMIT=$(SHA) docker compose
APP_URL := http://localhost:8080

.PHONY: help up db down clean logs ps check-fresh test web-test verify install-hooks mysql mysql-rds rds-shell

help:
	@grep -E '^[a-z-]+:.*?##' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

up: ## Rebuild and start db + app at the current commit, then check it is fresh
	$(COMPOSE) up -d --build
	@$(MAKE) --no-print-directory wait-healthy
	@echo ">> app: $(APP_URL)"
	@$(MAKE) --no-print-directory check-fresh

db: ## Start just the database (run the app yourself with ./mvnw)
	$(COMPOSE) up -d db

down: ## Stop and remove the stack (keeps the data volume)
	$(COMPOSE) down

clean: ## Stop the stack and delete the data volume (destroys local data)
	$(COMPOSE) down -v

logs: ## Tail the app logs
	$(COMPOSE) logs -f app

ps: ## Show the stack
	$(COMPOSE) ps

# Block a commit/push when the running app is not the commit you are on — the
# stale-image trap that hid a schema change. A no-op when nothing is running.
check-fresh: ## Fail if a running app was built from a different commit
	@CID=$$($(COMPOSE) ps -q app 2>/dev/null); \
	if [ -z "$$CID" ]; then echo ">> no app container running; nothing to check"; exit 0; fi; \
	RUNNING=$$(docker inspect -f '{{ index .Config.Labels "org.opencontainers.image.revision" }}' $$CID 2>/dev/null || true); \
	if [ -z "$$RUNNING" ] || [ "$$RUNNING" = "unknown" ]; then \
		echo ">> app container has no commit label — it predates this guard or was not built here"; \
		echo "   rebuild it: make up"; exit 1; \
	fi; \
	if [ "$$RUNNING" != "$(SHA)" ]; then \
		echo ">> STALE: running app is $$RUNNING, HEAD is $(SHA)"; \
		echo "   the local stack does not match this commit — run: make up"; exit 1; \
	fi; \
	echo ">> fresh: running app matches HEAD ($(SHA))"

wait-healthy:
	@echo ">> waiting for the app to answer /actuator/health ..."
	@for i in $$(seq 1 60); do \
		if curl -fsS $(APP_URL)/actuator/health >/dev/null 2>&1; then \
			echo ">> healthy"; exit 0; fi; \
		sleep 2; \
	done; \
	echo ">> app did not become healthy in time; see: make logs"; exit 1

test: ## Build and test the JVM app (what CI runs for `test`)
	./mvnw -B --no-transfer-progress verify

web-test: ## Run the web tests (what CI runs for `web`)
	cd web && npm ci && npm test && npm run build

verify: test web-test check-fresh ## Everything CI checks, plus the local freshness guard

install-hooks: ## Point git at the version-controlled hooks in .githooks
	git config core.hooksPath .githooks
	@echo ">> git hooks installed (core.hooksPath=.githooks)"

mysql: ## Open a MySQL prompt on the local docker db (phlaude/phlaude)
	@$(COMPOSE) exec db mysql -u phlaude -pphlaude phlaude

mysql-rds: ## MySQL prompt on the private RDS via an SSM tunnel (BASTION_INSTANCE_ID=i-...)
	@scripts/connect-rds.sh

rds-shell: ## Provision a throwaway bastion + SSM tunnel, then a MySQL prompt on RDS
	@scripts/mysql-prompt.sh
