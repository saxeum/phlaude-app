# phlaude-app

A small Spring Boot REST API for a single **Customer** entity, generated from
an OpenAPI spec (spec-first / API-first).

- **Group / package:** `com.phlaude`
- **Artifact:** `phlaude-app`
- **Framework:** Spring Boot 4.2.0, Java 27
- **Spec:** `src/main/resources/openapi/customers.yaml`

## How it works

The build generates Spring interfaces and DTOs from `customers.yaml` via the
`openapi-generator-maven-plugin` (`spring` generator, `interfaceOnly=true`).
Generated code lands in `target/generated-sources/openapi` and is **not**
committed. You never edit it — you implement the generated `CustomersApi`
interface:

```
customers.yaml ──(openapi-generator)──▶ CustomersApi + model DTOs
                                              ▲ implements
                              CustomerController ┘
```

- Routing, request/response mapping and bean validation come from the spec.
- `CustomerController` supplies only the behaviour; `CustomerService` is a
  JDBC store backed by **MySQL**, so all app instances share one dataset.

## Endpoints

| Method | Path             | Description        |
| ------ | ---------------- | ------------------ |
| GET    | `/customers`     | List customers     |
| POST   | `/customers`     | Create a customer  |
| GET    | `/customers/{id}`| Get one by id      |
| PUT    | `/customers/{id}`| Update             |
| DELETE | `/customers/{id}`| Delete             |

## Commands

| Command | What it does |
| --- | --- |
| `mvn clean` | Deletes `target/`. |
| `mvn compile` | Generates sources and compiles (codegen runs first). |
| `mvn test` | Runs tests via surefire. Integration tests spin up MySQL through Testcontainers, so **Docker must be running**. |
| `mvn package` | Builds the executable Spring Boot jar. |
| `mvn verify` | Full check: test + package. |
| `mvn spring-boot:run` | Runs the app directly from the build. |

### Run it

Two ways: run the app against a MySQL you start yourself, or let Docker Compose
bring up both.

**With Docker Compose** (db + app together) — use `make up`, not a bare
`docker compose up`. A plain `up` reuses the existing image, so a schema change
appears "missing" until you rebuild; `make` always rebuilds from the commit you
are on and then proves it:

```sh
make up            # rebuild + start, then check the app matches HEAD
make db            # just the database, if you'll run the app yourself
make logs          # tail the app
make down          # stop (keeps data); make clean also drops the volume
```

`make check-fresh` compares the running container's `GIT_COMMIT` label with HEAD
and fails if they differ. The `pre-commit` and `pre-push` hooks run it for you
(a no-op when nothing is running, so a cold clone and CI are unaffected). Enable
the hooks once per clone:

```sh
make install-hooks # git config core.hooksPath .githooks
```

If you drive Compose directly, remember the stack is the `phlaude` project; the
container is `phlaude-app-1` and the volume is `phlaude_db-data` (both pinned in
`docker-compose.yml`, so a directory rename cannot strand them).

**With a local/other MySQL** — point the app at it via env (defaults shown):

```sh
export DB_URL=jdbc:mysql://localhost:3306/phlaude
export DB_USERNAME=phlaude
export DB_PASSWORD=phlaude
mvn spring-boot:run              # starts on :8080
# or build a jar:
mvn package && java -jar target/phlaude-app-1.0-SNAPSHOT.jar
```

The schema (`schema.sql`) is applied on startup. Because state is in the shared
database and not in each process, running **more than one instance** no longer
splits the data:

```sh
docker compose up -d db
mvn spring-boot:run &            # instance A on :8080
SERVER_PORT=8081 mvn spring-boot:run &   # instance B on :8081
# a create on one is visible on the other
curl -X POST localhost:8080/customers -H 'Content-Type: application/json' \
  -d '{"name":"Grace","email":"grace@example.com"}'
curl localhost:8081/customers/1
```

```sh
curl localhost:8080/customers
curl -X POST localhost:8080/customers \
  -H 'Content-Type: application/json' \
  -d '{"name":"Ada","email":"ada@example.com"}'
curl localhost:8080/customers/1
curl -X PUT localhost:8080/customers/1 \
  -H 'Content-Type: application/json' \
  -d '{"name":"Ada L.","email":"ada@example.com"}'
curl -X DELETE localhost:8080/customers/1
```

## CLI

`bin/phlaude` wraps the common tasks. It prefers `./mvnw` and falls back to `mvn`.

```sh
./bin/phlaude build           # mvn compile (runs codegen)
./bin/phlaude test            # mvn test
./bin/phlaude verify          # mvn verify
./bin/phlaude start           # build + start the server (blocks)
./bin/phlaude clean
./bin/phlaude rebuild         # clean verify
./bin/phlaude describe package
./bin/phlaude help
```

## Containers & AWS (ECS Fargate)

The app is packaged as a container and deployable to AWS ECS Fargate.

### Container

`Dockerfile` is a multi-stage build that **compiles nothing**:

- **layer stage**: `eclipse-temurin:27-jre` extracts Spring Boot's **layers**
  (`java -Djarmode=tools ... extract --layers`) from the jar built outside the
  image.
- **runtime stage**: `eclipse-temurin:27-jre`, installs `curl` for the health
  check, runs as a non-root user, and copies the layers so dependencies form a
  cacheable image layer.

The jar is the image's only input, built once — `./mvnw verify` in CI's `test`
job, or `make jar` locally. Nothing is compiled in the image, so a commit is built
by Maven once rather than once per job.

```sh
make jar                                  # build the jar the image consumes
docker build -t phlaude-app:local .
docker run -p 8080:8080 phlaude-app:local
curl localhost:8080/actuator/health
```

`make smoke-image` does the whole thing — jar, image, then a throwaway MySQL and a
wait on `/actuator/health/readiness`.

JVM sizing in the image uses `-XX:MaxRAMPercentage=75.0` (heap tracks the
container limit) and `-XX:+ExitOnOutOfMemoryError` (fail fast so ECS restarts).

### Health probes

Actuator is enabled for ECS and ALB:

| Path | Purpose |
| --- | --- |
| `/actuator/health/liveness`  | restart the task if stuck |
| `/actuator/health/readiness` | take out of rotation until ready |

The ALB target group health-checks **readiness**; the ECS task definition
health-checks **liveness**.

### Infrastructure

`terraform/` provisions ECR, a VPC (public subnets for the tasks, private for the
DB), an internal ALB, an ECS cluster + Fargate service, an **RDS MySQL** instance
whose master password lives in **Secrets Manager**, and a CloudFront distribution
that terminates TLS for the API at `https://api.phlaude.com`. DNS is managed in
**Cloudflare** (registrar lock prevents a nameserver move to Route 53). See
`terraform/README.md`. Quick version:

```sh
cd terraform
terraform init
make -C .. deploy                                        # build and push HEAD's image
terraform apply -var image_tag="$(git rev-parse HEAD)"    # deploy that tag
```

After the first deploy, merging to `master` does both: CI builds the SHA image
and applies with that tag.

### Reaching the database

RDS lives in the private subnets and admits only the service security group, so
there is no direct route from a laptop. `mysql-prompt.sh` stands up a throwaway
EC2 jumphost in that VPC, carries the service SG, port-forwards 3306 over SSM
Session Manager, and drops you into a prompt:

```sh
make mysql-rds                   # or: ./scripts/mysql-prompt.sh
```

It tears the jumphost down on exit, and as a backstop the instance
self-terminates after `TTL_MINUTES` (default 180), so an interrupted run cannot
strand an instance.

## Editor / IDE setup (Zed, VS Code, Eclipse)

The generated sources live under `target/`, which editors do **not** treat as a
source root by default. Two things make LSP/editor resolution work:

1. `build-helper-maven-plugin:add-source` registers
   `target/generated-sources/openapi/src/main/java` as a source root. m2e (used
   by jdtls / Zed's Java extension) ships lifecycle metadata for this goal, so
   after a Maven re-import the generated code resolves.
2. The generated files must exist on disk. Editors index what's there; they do
   not run generators. Run a build once: `mvn generate-sources`.

**After changing the POM or cloning**, force a re-import so the editor picks up
the source root:

- Zed: command palette → `zed: reload window` (or restart the Java language server).
- If stale errors persist, the jdtls workspace cache is out of date. Its
  location is printed in `~/.local/share/zed/logs/Zed.log` (a `jdtls-<hash>`
  dir under `~/.cache`). Close Zed, move that dir aside, reopen the project.

Symptom of a stale cache: errors like `CustomersApi cannot be resolved to a
type` and an m2e marker *"Project configuration is not up-to-date with
pom.xml"*.

## Maven wrapper

The repo ships a Maven wrapper, so it builds with a pinned Maven version
without a system install:

```sh
./mvnw -v
./mvnw clean verify
```

Config: `.mvn/wrapper/maven-wrapper.properties`.

## Notes on the generated contract

- `useSpringBoot4` + `useJackson3` target the Spring Boot 4 / Jackson 3 stack.
- `interfaceOnly=true` generates interfaces only — no `@RestController`, no
  routing scaffolding to delete.
- `useBeanValidation=true` turns spec constraints (`required`, `minLength`,
  `format: email`) into Jakarta Validation annotations, which is why an invalid
  POST returns `400` with no hand-written validation code.
- Test support is modular in Spring Boot 4: `@AutoConfigureMockMvc` now lives in
  `spring-boot-starter-webmvc-test`, not `spring-boot-starter-test`.

## Docs

| File | What it covers |
| --- | --- |
| `docs/runbook.md` | Operating the deployed stack: endpoints, probes, common failures. |
| `docs/todo.md` | The live backlog, by priority. |
| `docs/DORA.md` | The four delivery metrics and how this stack would produce them (epic #21). |
| `docs/web-frontend-plan.md` | How the React app is hosted on the existing edge. |
| `docs/bff-google-auth.md` | Google sign-in for the UI as a backend-for-frontend, and why not in the browser (`docs/bff-flow.svg`). |
