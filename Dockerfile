# syntax=docker/dockerfile:1

# ---------- layer stage ----------
# Nothing is compiled here. The jar is built once — `./mvnw verify` in the CI
# `test` job (test + package), or `make jar` locally — and handed in as
# target/phlaude-app-1.0-SNAPSHOT.jar. Compiling here as well meant a commit was
# built by Maven in the test job, again in this build, and a third time on
# master; it also pulled the Maven distribution over the network on every build
# (which Maven Central once rate-limited with an HTTP 429). This stage only
# extracts the Spring Boot layers, so the rarely-changing dependency layer stays
# cacheable on its own.
FROM eclipse-temurin:27-jre AS build
WORKDIR /workspace
COPY target/phlaude-app-1.0-SNAPSHOT.jar app.jar
RUN java -Djarmode=tools -jar app.jar extract --layers --launcher

# ---------- runtime stage ----------
FROM eclipse-temurin:27-jre
WORKDIR /app

# The commit this image was built from. CI passes the git SHA to both the tag and
# this label; locally `make up` passes HEAD. Lets a running container be told
# apart from one built at an older commit.
ARG GIT_COMMIT=unknown
LABEL org.opencontainers.image.revision=$GIT_COMMIT

# curl for the ECS container health check; then a non-root user
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 1001 appuser

# copy layers least-changed to most-changed for best cache reuse
COPY --from=build /workspace/app/dependencies/ ./
COPY --from=build /workspace/app/spring-boot-loader/ ./
COPY --from=build /workspace/app/snapshot-dependencies/ ./
COPY --from=build /workspace/app/application/ ./

USER appuser
EXPOSE 8080

# MaxRAMPercentage: size heap from the container limit, not the host.
# -XX:+ExitOnOutOfMemoryError so ECS restarts the task instead of limping.
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75.0 -XX:+ExitOnOutOfMemoryError -XX:+UseContainerSupport"
ENV SERVER_PORT=8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS org.springframework.boot.loader.launch.JarLauncher"]
