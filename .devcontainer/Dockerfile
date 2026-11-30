FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

USER root
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        curl \
        libsqlite3-dev \
        libwebsockets-dev \
        python3 \
    && rm -rf /var/lib/apt/lists/*

RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
      amd64) sha256="58882f65fcde335484857d595a6e7c1836eb2b125f78652fcfc813ad74ee348d" ;; \
      arm64) sha256="1c381a63d29aebb689ff7d261021a7ff690716316ec8e4f05a8f94edc3d04aba" ;; \
      *) echo "Unsupported architecture for DuckDB CLI" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/duckdb/duckdb/releases/download/v1.4.4/duckdb_cli-linux-$(dpkg --print-architecture).gz" \
      -o /tmp/duckdb.gz; \
    echo "$sha256  /tmp/duckdb.gz" | sha256sum -c -; \
    gunzip -c /tmp/duckdb.gz > /usr/local/bin/duckdb; \
    chmod 0755 /usr/local/bin/duckdb; \
    rm /tmp/duckdb.gz; \
    duckdb --version

USER vscode
ENV PATH="/home/vscode/.elan/bin:${PATH}"
RUN curl -fsSL https://elan.lean-lang.org/elan-init.sh \
    | sh -s -- -y --default-toolchain none

COPY lean-toolchain /tmp/lean-toolchain
RUN elan toolchain install "$(cat /tmp/lean-toolchain)"
