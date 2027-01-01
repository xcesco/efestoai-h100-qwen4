# syntax=docker/dockerfile:1
# EfestoAI H100 Qwen4 — multi-stage image (linux/amd64, Hopper sm_90a).
#
#   builder : CUDA 13.0.2 devel + pinned Rust toolchain. Applies
#             patches/h100-nvl on top of upstream/perence (git submodule,
#             pinned sha) and builds, reproducibly (cargo --locked):
#               - perence-h100 + h100-pack  (--features hopper --bins)
#               - perence-hub + perence-probe (monitoring backend)
#   web     : node 22 — builds PerenceUI (Vite/Svelte) with the EfestoAI
#             path/node-id patches, base /ui/.
#   runtime : CUDA 13.0.2 runtime + nginx + python3 + the four binaries +
#             web dist + gateway scripts. NO checkpoint, NO tokenizer, NO
#             compiler, NO caches (weights are bind-mounted read-only).
#
# Pins move together — scripts/verify-pins.sh checks them:
#   CUDA_*_DIGEST, NODE_IMAGE_DIGEST, PERENCE_REF (submodule sha),
#   RUST_TOOLCHAIN. RUSTFLAGS target-cpu is a build arg (portability vs
#   peak: see docs/build-from-source.md and the 1.0.0 A/B measurement).

ARG CUDA_VERSION=13.0.2
ARG UBUNTU_TAG=22.04
ARG CUDA_DEVEL_DIGEST=sha256:1c517d4fb96528c8999e14e6e6b16d7e2ff9ae8d194fd788d60fdc88e693e982
ARG CUDA_RUNTIME_DIGEST=sha256:f6e92fc2e0db221671325ff1a0e8725422de63b85d777f8aa8efc1858309ab53
ARG NODE_IMAGE_DIGEST=sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e
ARG RUST_TOOLCHAIN=1.101.0
ARG PERENCE_REF=a2c1e654cbb68da42ed0721670a873b5ea37ed44

# ---------------------------------------------------------------- builder
# H100-only distribution: every stage is pinned to linux/amd64 (Hopper
# sm_90a). No other architecture is supported — the installer refuses
# non-x86_64 hosts and the manifest declares platforms: ["linux/amd64"].
FROM --platform=linux/amd64 nvidia/cuda:${CUDA_VERSION}-devel-ubuntu${UBUNTU_TAG}@${CUDA_DEVEL_DIGEST} AS builder

ARG RUST_TOOLCHAIN
ARG TARGET_CPU=x86-64-v3
ENV RUSTUP_HOME=/opt/rustup \
    CARGO_HOME=/opt/cargo \
    PATH=/opt/cargo/bin:/usr/local/cuda/bin:${PATH} \
    LIBRARY_PATH=/usr/local/cuda/lib64/stubs \
    RUSTFLAGS="-C target-cpu=${TARGET_CPU}"

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        build-essential curl ca-certificates pkg-config libssl-dev git cmake patch \
    && rm -rf /var/lib/apt/lists/*

RUN curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs -o /tmp/rustup-init.sh \
    && sh /tmp/rustup-init.sh -y --profile minimal --no-modify-path \
         --default-toolchain "${RUST_TOOLCHAIN}" \
    && chmod -R a+rX /opt/rustup /opt/cargo \
    && rm /tmp/rustup-init.sh \
    && rustc --version && cargo --version && nvcc --version | tail -1

COPY upstream/perence /src
COPY patches/h100-nvl /patches

WORKDIR /src
RUN set -eux; \
    for p in /patches/*.patch; do \
        echo "== applying $p"; \
        git apply --verbose "$p" || patch -p1 < "$p"; \
    done

# No GPU in the build (kernels are compiled for sm_90a, not run).
RUN test ! -e /dev/nvidia0 || echo "WARNING: GPU visible at build time"

RUN cargo build --release --locked -j"$(nproc)" -p perence-h100 --features hopper --bins \
    && cargo build --release --locked -j"$(nproc)" -p perence-hub -p perence-probe

# engine.sh (the unified-stack capture wrapper, shipped verbatim) execs
# /opt/perence-h100 — the engine binary therefore gets its own stage
# directory; the monitoring binaries follow under /stage/bin.
RUN mkdir -p /stage/engine /stage/bin \
    && cp target/release/perence-h100 /stage/engine/ \
    && cp target/release/perence-hub target/release/perence-probe \
          target/release/h100-pack /stage/bin/ \
    && ls -lhR /stage \
    && ldd /stage/engine/perence-h100 | sed -n '1,12p'

# ------------------------------------------------------------------- web
FROM --platform=linux/amd64 node:22-bookworm-slim@${NODE_IMAGE_DIGEST} AS web

ARG EFESTOAI_NODE_ID=h100-nvl
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        python3 git \
    && rm -rf /var/lib/apt/lists/*

COPY upstream/perence/web/PerenceUI /ui
COPY scripts/gateway/patch-ui.py /patch/patch-ui.py
COPY scripts/gateway/dashboard-h100 /patch/dashboard-h100

# EfestoAI console patches: /api,/ws -> /ui/api,/ui/ws and the live panel
# (node id baked at build time; the entrypoint registers the same id).
RUN EFESTOAI_NODE_ID="${EFESTOAI_NODE_ID}" python3 /patch/patch-ui.py /ui

WORKDIR /ui
RUN npm ci --no-audit --no-fund \
    && npm run build -- --base=/ui/ \
    && grep -q '/ui/assets/' dist/index.html

# ---------------------------------------------------------------- runtime
FROM --platform=linux/amd64 nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu${UBUNTU_TAG}@${CUDA_RUNTIME_DIGEST} AS runtime

ARG IMAGE_VERSION=1.0.0
ARG BUILD_SHA=unknown
ARG BUILD_DATE=unknown
ARG PERENCE_REF
ARG PERENCE_SHA=unknown
ARG EFESTOAI_NODE_ID=h100-nvl

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        nginx curl python3 openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# /opt/perence-h100: the exact path engine.sh execs (verbatim from the H100
# unified stack). /opt/perence/: monitoring backend (perence-hub/probe) and
# the h100-pack packing tool.
COPY --from=builder /stage/engine/perence-h100 /opt/perence-h100
COPY --from=builder /stage/bin/ /opt/perence/
COPY --from=web /ui/dist /web/
COPY scripts/gateway/auth.py /auth.py
COPY scripts/gateway/live.py /live.py
COPY scripts/gateway/engine.sh /engine.sh
COPY scripts/gateway/nginx.conf /etc/nginx/nginx.conf
COPY scripts/gateway/transport.sh /usr/local/bin/gateway-transport
COPY scripts/container-entrypoint.sh /usr/local/bin/container-entrypoint.sh

RUN chmod +x /usr/local/bin/container-entrypoint.sh /usr/local/bin/gateway-transport /engine.sh \
    && mkdir -p /events /feed /runs /web/efesto /tls

# ---------------------------------------------------------------- 1.0.1
# Size pruning (option 1, measured on the 1.0.0 image): the engine links
# ONLY libcudart + libcublas + libcublasLt (ldd-verified); nothing else in
# the image uses CUDA (perence-hub/probe/h100-pack/nginx/python3/curl/
# openssl: zero CUDA deps). cuda-compat (307 MiB) is never wired:
# container-entrypoint.sh replaces the NVIDIA entrypoint, and libcuda.so.1
# comes from the host driver via the NVIDIA runtime (R580+ required).
# Keep the three libraries the engine needs; drop every other library,
# compat, headers, CLI tools and docs from the CUDA tree.
RUN set -eux; \
    CU="$(readlink -f /usr/local/cuda)"; \
    LIB="$CU/targets/x86_64-linux/lib"; \
    find "$LIB" -maxdepth 1 -name '*.so*' \
        ! -name 'libcudart.so*' ! -name 'libcublas.so*' ! -name 'libcublasLt.so*' \
        -delete; \
    rm -rf "$CU/compat" "$CU/include" "$CU/bin" "$CU/share"; \
    ls -lh "$LIB"

ENV EFESTOAI_NODE_ID=${EFESTOAI_NODE_ID} \
    PERENCE_PORT=18000 \
    PERENCE_LOG_USAGE=1 \
    HOME=/tmp

EXPOSE 8000

LABEL org.opencontainers.image.title="efestoai-h100-qwen4" \
      org.opencontainers.image.description="Qwen4-35B-A3B H8 FP8 inference on NVIDIA H100 — EfestoAI containerized distribution of the Perence engine with integrated DFlash2 speculative decoding, OpenAI-compatible API and monitoring console" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.source="https://github.com/xcesco/efestoai-h100-qwen4" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.revision="${BUILD_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      io.efestoai.perence.upstream-ref="${PERENCE_REF}" \
      io.efestoai.perence.upstream-revision="${PERENCE_SHA}" \
      io.efestoai.checkpoint.repo="EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2" \
      io.efestoai.checkpoint.format="PRCH8F01 (H8, FP8 E4M3 + integrated DFlash2 BF16)"

WORKDIR /
ENTRYPOINT ["/usr/local/bin/container-entrypoint.sh"]

# ---------------------------------------------------------------- publish
# Final stage = the published image: ONE flattened layer carrying the
# pruned rootfs. Without it the manifest would still reference the CUDA
# base's big library layer (the whiteouts above don't shrink the registry:
# measured 1.57 GiB -> ~0.65 GiB compressed). COPY --from does not carry
# the source stage's image config, so ENV/LABEL/ENTRYPOINT/EXPOSE are
# re-declared here with the runtime stage's values; the runtime stage
# stays usable with --target runtime for debugging.
FROM scratch AS publish

ARG IMAGE_VERSION=1.0.0
ARG BUILD_SHA=unknown
ARG BUILD_DATE=unknown
ARG PERENCE_REF
ARG PERENCE_SHA=unknown
ARG EFESTOAI_NODE_ID=h100-nvl
ARG CUDA_VERSION=13.0.2

COPY --from=runtime / /

ENV NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility \
    NVIDIA_REQUIRE_CUDA="cuda>=13.0 brand=unknown,driver>=535,driver<536 brand=grid,driver>=535,driver<536 brand=tesla,driver>=535,driver<536 brand=nvidia,driver>=535,driver<536 brand=quadro,driver>=535,driver<536 brand=quadrortx,driver>=535,driver<536 brand=nvidia,driver>=535,driver<536 brand=nvidiartx,driver>=535,driver<536 brand=vapps,driver>=535,driver<536 brand=vpc,driver>=535,driver<536 brand=vcs,driver>=535,driver<536 brand=vws,driver>=535,driver<536 brand=cloudgaming,driver>=535,driver<536 brand=unknown,driver>=550,driver<551 brand=grid,driver>=550,driver<551 brand=tesla,driver>=550,driver<551 brand=nvidia,driver>=550,driver<551 brand=quadro,driver>=550,driver<551 brand=quadrortx,driver>=550,driver<551 brand=nvidia,driver>=550,driver<551 brand=nvidiartx,driver>=550,driver<551 brand=vapps,driver>=550,driver<551 brand=vpc,driver>=550,driver<551 brand=vcs,driver>=550,driver<551 brand=vws,driver>=550,driver<551 brand=cloudgaming,driver>=550,driver<551 brand=unknown,driver>=565,driver<566 brand=grid,driver>=565,driver<566 brand=tesla,driver>=565,driver<566 brand=nvidia,driver>=565,driver<566 brand=quadro,driver>=565,driver<566 brand=quadrortx,driver>=565,driver<566 brand=nvidia,driver>=565,driver<566 brand=nvidiartx,driver>=565,driver<566 brand=vapps,driver>=565,driver<566 brand=vpc,driver>=565,driver<566 brand=vcs,driver>=565,driver<566 brand=vws,driver>=565,driver<566 brand=cloudgaming,driver>=565,driver<566 brand=unknown,driver>=570,driver<571 brand=grid,driver>=570,driver<571 brand=tesla,driver>=570,driver<571 brand=nvidia,driver>=570,driver<571 brand=quadro,driver>=570,driver<571 brand=quadrortx,driver>=570,driver<571 brand=nvidia,driver>=570,driver<571 brand=nvidiartx,driver>=570,driver<571 brand=vapps,driver>=570,driver<571 brand=vpc,driver>=570,driver<571 brand=vcs,driver>=570,driver<571 brand=vws,driver>=570,driver<571 brand=cloudgaming,driver>=570,driver<571 brand=unknown,driver>=575,driver<576 brand=grid,driver>=575,driver<576 brand=tesla,driver>=575,driver<576 brand=nvidia,driver>=575,driver<576 brand=quadro,driver>=575,driver<576 brand=quadrortx,driver>=575,driver<576 brand=nvidia,driver>=575,driver<576 brand=nvidiartx,driver>=575,driver<576 brand=vapps,driver>=575,driver<576 brand=vpc,driver>=575,driver<576 brand=vcs,driver>=575,driver<576 brand=vws,driver>=575,driver<576 brand=cloudgaming,driver>=575,driver<576" \
    LD_LIBRARY_PATH=/usr/local/nvidia/lib:/usr/local/nvidia/lib64:/usr/local/cuda/lib64 \
    PATH=/usr/local/nvidia/bin:/usr/local/cuda/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    CUDA_VERSION=${CUDA_VERSION} \
    EFESTOAI_NODE_ID=${EFESTOAI_NODE_ID} \
    PERENCE_PORT=18000 \
    PERENCE_LOG_USAGE=1 \
    HOME=/tmp

EXPOSE 8000

LABEL org.opencontainers.image.title="efestoai-h100-qwen4" \
      org.opencontainers.image.description="Qwen4-35B-A3B H8 FP8 inference on NVIDIA H100 — EfestoAI containerized distribution of the Perence engine with integrated DFlash2 speculative decoding, OpenAI-compatible API and monitoring console" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.source="https://github.com/xcesco/efestoai-h100-qwen4" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.revision="${BUILD_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      io.efestoai.perence.upstream-ref="${PERENCE_REF}" \
      io.efestoai.perence.upstream-revision="${PERENCE_SHA}" \
      io.efestoai.checkpoint.repo="EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2" \
      io.efestoai.checkpoint.format="PRCH8F01 (H8, FP8 E4M3 + integrated DFlash2 BF16)"

WORKDIR /
ENTRYPOINT ["/usr/local/bin/container-entrypoint.sh"]