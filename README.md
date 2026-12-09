# phlaude-app

A standard Java hello world application built with Maven.

- **Group / package:** `com.phlaude`
- **Artifact:** `phlaude-app`
- **Main class:** `com.phlaude.App`

## Requirements

- JDK 27 (the build targets Java 27 via `maven.compiler.release`)
- Apache Maven 3.10+ (or use the bundled `./mvnw` wrapper — no install needed)

## Commands

Every command is run from the project root.

| Command | What it does |
| --- | --- |
| `mvn clean` | Deletes the `target/` directory. |
| `mvn compile` | Compiles `src/main/java` to `target/classes`. |
| `mvn test` | Compiles and runs unit tests (`surefire`). |
| `mvn package` | Compiles, tests, and builds the jar (thin + fat jar). |
| `mvn verify` | Runs `test` plus any package-phase checks. |
| `mvn install` | Packages and installs the artifact into the local repo. |
| `mvn deploy` | Publishes the artifact to a remote repository. |
| `mvn exec:java` | Runs `com.phlaude.App` in place (exec plugin). |

### Examples

```sh
# Build, test, and create the fat jar
mvn clean package

# Run the fat jar directly
java -jar target/phlaude-app-1.0-SNAPSHOT.jar Phlaude   # -> Hello, Phlaude!

# Run without packaging, passing an argument
mvn exec:java -Dexec.args="Maven"                        # -> Hello, Maven!
```

### Phase-to-goal mapping

`mvn help:describe -Dcmd=package` shows which goals are bound to each phase:

```
process-resources  -> maven-resources-plugin:resources
compile            -> maven-compiler-plugin:compile
test-compile       -> maven-compiler-plugin:testCompile
test               -> maven-surefire-plugin:test
package            -> maven-jar-plugin:jar (+ maven-shade-plugin:shade)
install            -> maven-install-plugin:install
deploy             -> maven-deploy-plugin:deploy
```

> Note: Maven has no `make`-style "list targets" command. Use
> `mvn help:describe -Dcmd=<phase>` for the phases, or
> `mvn help:describe -Dplugin=<groupId>:<artifactId>` for a plugin's goals.

## CLI

`bin/phlaude` wraps the common tasks so you don't have to remember the Maven
incantations. It cd's to the project root, so it works from anywhere.

```sh
./bin/phlaude build               # mvn compile
./bin/phlaude test                # mvn test
./bin/phlaude package             # mvn package
./bin/phlaude verify              # mvn verify
./bin/phlaude clean               # mvn clean
./bin/phlaude rebuild             # mvn clean verify
./bin/phlaude run Phlaude         # build fat jar, then run it -> Hello, Phlaude!
./bin/phlaude exec CLI            # run in place via exec plugin -> Hello, CLI!
./bin/phlaude size                # show the fat jar size
./bin/phlaude describe package    # goals bound to a phase
./bin/phlaude help
```

The CLI prefers `./mvnw` when it exists and falls back to a system `mvn`.
Override with `MVN=...`, e.g. `MVN=mvn ./bin/phlaude test`.

## Maven wrapper

The repo ships a Maven wrapper, so it builds with a pinned Maven version
**without a system Maven install** — useful on a fresh machine or in CI.

```sh
./mvnw -v              # shows the pinned Maven 3.10.0 (downloaded on first use)
./mvnw clean verify    # identical to `mvn clean verify`
```

The pinned version and distribution URL live in
`.mvn/wrapper/maven-wrapper.properties`. `mvnw` is the Unix script and
`mvnw.cmd` the Windows one.


## Plugins

| Plugin | Purpose |
| --- | --- |
| `maven-surefire-plugin` | Runs unit tests during the `test` phase. |
| `maven-shade-plugin` | Builds a self-contained executable fat jar with `Main-Class` set. |
| `exec-maven-plugin` | `mvn exec:java` runs the app without packaging. |
