ARG RUST_BUILDER=rust:1.97-slim-bookworm@sha256:2775a09d208ff0d7c1f50490c45b62db929e87ba1dcbc3f2132ac71a704bcdd3
ARG TESSERIX_RUNTIME=gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd
FROM ${RUST_BUILDER} AS build
WORKDIR /src

# `rust:* -slim` deliberately excludes the native build toolchain.  The
# managed-provider and Temporal dependency graph compiles native code, so keep
# the compiler available only in this disposable build stage.
RUN apt-get update \
    && apt-get install --no-install-recommends -y \
        build-essential \
        libprotobuf-dev \
        pkg-config \
        protobuf-compiler \
    && rm -rf /var/lib/apt/lists/*

COPY Cargo.toml Cargo.lock ./
COPY crates ./crates
RUN cargo build --locked --release \
    -p ocr-service --bin ocr-service --bin ocr-healthcheck \
    -p ocr-service --bin document-intelligence-mcp \
    -p ocr-parser-sandbox --bin ocr-parser-sandbox \
    -p ocr-temporal --bin ocr-dispatch-worker --bin ocr-execution-worker

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS init
RUN apt-get update && apt-get install --no-install-recommends -y tini \
    && rm -rf /var/lib/apt/lists/*

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS native-text
COPY ci/install-native-text.sh /tmp/install-native-text.sh
RUN sh /tmp/install-native-text.sh

FROM ${TESSERIX_RUNTIME}
COPY --from=native-text /native/ /
COPY --from=init /usr/bin/tini /usr/bin/tini
COPY --from=init /usr/share/doc/tini/copyright /usr/share/doc/tini/copyright
COPY LICENSE /licenses/document-intelligence.LICENSE
WORKDIR /app
USER 10001:10001
LABEL org.opencontainers.image.source="https://github.com/tesserix/document-intelligence" \
      org.opencontainers.image.licenses="Apache-2.0"
COPY --from=build --chown=10001:10001 /src/target/release/ocr-service /app/ocr-service
COPY --from=build --chown=10001:10001 /src/target/release/document-intelligence-mcp /app/document-intelligence-mcp
COPY --from=build --chown=10001:10001 /src/target/release/ocr-dispatch-worker /app/ocr-dispatch-worker
COPY --from=build --chown=10001:10001 /src/target/release/ocr-execution-worker /app/ocr-execution-worker
COPY --from=build --chown=10001:10001 /src/target/release/ocr-parser-sandbox /app/ocr-parser-sandbox
HEALTHCHECK --interval=30s --timeout=4s --start-period=10s CMD ["/app/ocr-healthcheck"]
ENTRYPOINT ["/usr/bin/tini", "--"]
COPY --from=build --chown=10001:10001 /src/target/release/ocr-healthcheck /app/ocr-healthcheck
EXPOSE 8080
CMD ["/app/ocr-service"]
