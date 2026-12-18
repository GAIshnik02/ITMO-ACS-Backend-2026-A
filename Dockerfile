# syntax=docker/dockerfile:1
FROM eclipse-temurin:23-jdk-alpine AS builder
ARG SERVICE
WORKDIR /app
COPY ${SERVICE}/gradlew ${SERVICE}/build.gradle ${SERVICE}/settings.gradle ./
COPY ${SERVICE}/gradle ./gradle
COPY ${SERVICE}/src ./src
RUN --mount=type=cache,target=/root/.gradle,sharing=locked \
    sed -i 's/\r$//' gradlew && chmod +x gradlew && \
    ./gradlew --no-daemon --build-cache --max-workers=2 bootJar
RUN java -XX:ActiveProcessorCount=2 -Djarmode=tools -jar build/libs/*.jar \
    extract --layers --destination /app/layers && \
    mv /app/layers/application/*.jar /app/layers/application/app.jar

FROM eclipse-temurin:23-jre-alpine
WORKDIR /app
COPY --link --from=builder /app/layers/dependencies/ ./
COPY --link --from=builder /app/layers/spring-boot-loader/ ./
COPY --link --from=builder /app/layers/snapshot-dependencies/ ./
COPY --link --from=builder /app/layers/application/ ./
ENTRYPOINT ["java", "-jar", "app.jar", "--spring.profiles.active=docker"]
