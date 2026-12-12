# Local development entry points. The rule the targets enforce: the running app
# is always built from the commit you are on, and `check-fresh` proves it. Use
# these instead of `docker compose up` so the image is rebuilt, not reused.
SHELL := /bin/bash
SHA := $(shell git rev-parse HEAD)
export GIT_COMMIT := $(SHA)

COMPOSE := GIT_COMMIT=$(SHA) docker compose
APP_URL := http://localhost:8080

.PHONY: help up db down clean logs ps check-fresh test web-test web-e2e verify install-hooks mysql mysql-rds dev-session jar build-image smoke-image deploy

help:
	@grep -E '^[a-z0-9-]+:.*?##' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

up: jar ## Rebuild and start db + app at the current commit, then check it is fresh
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

# The image's only input: the Spring Boot jar. Nothing is compiled in the image
# (see the Dockerfile), so the jar must exist before `docker build`. `make test`
# builds the same jar as part of `verify`; this target is the skip-tests variant
# for a quick image.
jar: ## Build the Spring Boot jar (the image's input; no Maven in the image)
	./mvnw -B --no-transfer-progress -DskipTests package

# Build the image this commit would deploy, tagged with the git SHA. What CI
# builds; run it locally to reproduce a failure without pushing.
build-image: jar ## Build the app image at HEAD (tag = git SHA)
	docker build --build-arg GIT_COMMIT=$(SHA) -t phlaude-app:$(SHA) .

# Boot the image against a throwaway MySQL and wait for the health probe. The
# only database it touches: never the compose db, never RDS. This is the
# pre-merge proof that the image starts and serves; PRs run it in CI.
smoke-image: build-image ## Boot the image vs a throwaway MySQL and check health
	scripts/smoke-image.sh phlaude-app:$(SHA)

# Build and push to ECR (operator convenience). CI runs its own docker/aws
# commands directly; this wraps them for a laptop. Needs terraform outputs and
# AWS credentials.
deploy: ## Build and push the image at HEAD to ECR
	scripts/deploy.sh $(SHA)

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

dev-session: ## Mint a local login cookie without a Google round-trip (prints SESSION=...)
	@scripts/dev-session.sh

# A browser test needs a running stack, which CI has no way to provide, so like
# check-fresh it is a no-op when nothing is up rather than a failure. Explicitly
# skipped, not silently passed: it prints why, so a missing e2e is visible.
web-e2e: ## End-to-end UI test: sign in with a minted session, create a customer (needs `make up` + vite)
	@if ! curl -fsS -o /dev/null $(APP_URL)/actuator/health 2>/dev/null; then \
		echo ">> web-e2e SKIPPED: backend not healthy on $(APP_URL) -- run: make up"; exit 0; \
	fi; \
	if ! curl -fsS -o /dev/null http://localhost:5173/ 2>/dev/null; then \
		echo ">> web-e2e SKIPPED: vite not answering on :5173 -- run: cd web && npm run dev"; exit 0; \
	fi; \
	COOKIE=$$(scripts/dev-session.sh --cookie-only) || exit 1; \
	DEV_SESSION_COOKIE=$$COOKIE node web/e2e/create-customer.mjs

verify: test web-test web-e2e check-fresh ## Everything CI checks, plus the e2e and the local freshness guard

install-hooks: ## Point git at the version-controlled hooks in .githooks
	git config core.hooksPath .githooks
	@echo ">> git hooks installed (core.hooksPath=.githooks)"

mysql: ## Open a MySQL prompt on the local docker db (phlaude/phlaude)
	@$(COMPOSE) exec db mysql -u phlaude -pphlaude phlaude

mysql-rds: ## MySQL prompt on the private RDS: provisions a throwaway bastion + SSM tunnel
	@scripts/mysql-prompt.sh
