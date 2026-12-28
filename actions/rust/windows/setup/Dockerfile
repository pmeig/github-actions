# Tools to build a Windows program on Linux: msvc programs (cargo-xwin), Wine for the tests, then makemsix for the .msix.
# cargo-xwin downloads the Microsoft CRT and Windows SDK at the first build, under the licence https://go.microsoft.com/fwlink/?LinkId=2086102

FROM rust:1-trixie AS tools
ENV PATH=/usr/lib/llvm-19/bin:$PATH CARGO_TARGET_DIR=/target XWIN_CACHE_DIR=/xwin WINEDEBUG=-all
RUN apt-get update && apt-get install -y --no-install-recommends clang clang-tools lld llvm cmake nasm wine wine64 xvfb xauth \
    && rm -rf /var/lib/apt/lists/*
# The toolchain and its components are the ones of rust-toolchain.toml: a missing one makes rustup update
# stable during the build, which fails on the files of a lower layer (os error 18).
WORKDIR /src
COPY rust-toolchain.toml ./
RUN rustup toolchain install && rustup target add x86_64-pc-windows-msvc \
    && cargo install cargo-xwin --locked

FROM rust:1-bookworm AS msix
RUN echo "deb http://deb.debian.org/debian bookworm-backports main" > /etc/apt/sources.list.d/bp.list && apt-get update \
    && apt-get install -y --no-install-recommends -t bookworm-backports cmake \
    && apt-get install -y --no-install-recommends clang zlib1g-dev libicu-dev git \
    && rm -rf /var/lib/apt/lists/*
RUN git init -q /opt/msix && cd /opt/msix \
    && git fetch -q --depth 1 https://github.com/microsoft/msix-packaging 25a65f5c1690930813bcc10cdf1d59fa865f2bb1 \
    && git checkout -q FETCH_HEAD \
    && { ./makelinux.sh --pack --skip-samples --skip-tests > /tmp/msix.log 2>&1 || { tail -30 /tmp/msix.log; exit 1; }; }
