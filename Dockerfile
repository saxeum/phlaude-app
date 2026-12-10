# syntax=docker/dockerfile:1

# ---------- build stage ----------
FROM eclipse-temurin:27-jdk AS build
WORKDIR /workspace
COPY . .
# skip tests here; they run in CI. Add -DskipTests=false if you want them in-image.
RUN ./mvnw -B -q clean package -DskipTests

# extract Spring Boot layers for cacheable image layers
WORKDIR /workspace/target
RUN java -Djarmode=tools -jar phlaude-app-1.0-SNAPSHOT.jar extract --layers --launcher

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
COPY --from=build /workspace/target/phlaude-app-1.0-SNAPSHOT/dependencies/ ./
COPY --from=build /workspace/target/phlaude-app-1.0-SNAPSHOT/spring-boot-loader/ ./
COPY --from=build /workspace/target/phlaude-app-1.0-SNAPSHOT/snapshot-dependencies/ ./
COPY --from=build /workspace/target/phlaude-app-1.0-SNAPSHOT/application/ ./

USER appuser
EXPOSE 8080

# MaxRAMPercentage: size heap from the container limit, not the host.
# -XX:+ExitOnOutOfMemoryError so ECS restarts the task instead of limping.
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75.0 -XX:+ExitOnOutOfMemoryError -XX:+UseContainerSupport"
ENV SERVER_PORT=8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS org.springframework.boot.loader.launch.JarLauncher"]
