# Job image for ai-delegate: Linux Swift for the Foundation-only JournalCore target.
# JournalStore / JournalPlatform need Apple frameworks; Package.swift leaves them out on Linux.
FROM ai-factory/executor-base:latest
USER root
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      binutils git gnupg2 libc6-dev libcurl4-openssl-dev libedit2 libgcc-13-dev libncurses-dev \
      libpython3-dev libsqlite3-0 libstdc++-13-dev libxml2-dev libz3-dev pkg-config tzdata unzip \
      zlib1g-dev curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG SWIFT=6.4.2
RUN curl -fsSL "https://download.swift.org/swift-${SWIFT}-release/ubuntu2404-aarch64/swift-${SWIFT}-RELEASE/swift-${SWIFT}-RELEASE-ubuntu24.04-aarch64.tar.gz" \
      | tar -xz -C /opt && ln -s /opt/swift-${SWIFT}-RELEASE-ubuntu24.04-aarch64 /opt/swift
ENV PATH=/opt/swift/usr/bin:$PATH
RUN swift --version
USER agent
