# The real agent CLIs, pinned, for the harness contract tests (card 585; OpenCode and Pi: card 747): each runs against
# the scripted mock model in this same container, with no network at run time (docker run --network none).
FROM node:26-bookworm-slim@sha256:c54438ba7af5c051f986abcbd084d07111a0c442343f3c27941806a4dddcb57c AS node

FROM ruby:4.0.10-slim
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm
ARG CLAUDE_CODE_VERSION=2.1.330
ARG CODEX_VERSION=0.166.0
ARG OPENCODE_VERSION=2.3.0
ARG PI_VERSION=1.5.2
ARG PLAYWRIGHT_VERSION=1.63.0
ARG HERMES_COMMIT=baef00bf4c6d9f009f19a7ecb3251849f4f7d54c
ARG AIMOCK_VERSION=1.48.1
ARG AIMOCK_SHA256=4443a32462d37cd76518df83777e8ce036088fec0b9bd5df7df24848b1dc52c9
ARG UV_VERSION=0.13.9
ARG UV_SHA256=a7fbaff2b9a271d85c1bdb540941090fd1ce011797b4abeb48e4dcd39c2471d5
# python3-pil + fonts-dejavu-core: the proof renderer (render_screens.py: a pane's ANSI capture → PNG, frames → GIF);
# chromium: the board page's screenshot in the same network namespace (board-e2e); playwright-core drives it for the
# README's harness GIFs (film_harness.mjs, board-e2e --film)
RUN apt-get update && apt-get install -y --no-install-recommends tmux git ca-certificates curl procps python3-pil \
    fonts-dejavu-core chromium \
 && rm -rf /var/lib/apt/lists/*
RUN npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" "@openai/codex@${CODEX_VERSION}" \
    "@opencode/cli@${OPENCODE_VERSION}" \
 && npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" "playwright-core@${PLAYWRIGHT_VERSION}"
RUN cd /tmp && npm pack "@copilotkit/aimock@${AIMOCK_VERSION}" --silent \
 && echo "${AIMOCK_SHA256}  /tmp/copilotkit-aimock-${AIMOCK_VERSION}.tgz" | sha256sum -c - \
 && npm install -g --ignore-scripts "/tmp/copilotkit-aimock-${AIMOCK_VERSION}.tgz" \
 && rm "/tmp/copilotkit-aimock-${AIMOCK_VERSION}.tgz"
RUN curl -fsSL -o /tmp/uv.tgz "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz" \
 && echo "${UV_SHA256}  /tmp/uv.tgz" | sha256sum -c - \
 && tar -xzf /tmp/uv.tgz --strip-components=1 -C /usr/local/bin && rm /tmp/uv.tgz \
 && git clone --filter=blob:none https://github.com/NousResearch/hermes-agent /opt/hermes \
 && git -C /opt/hermes checkout --detach "${HERMES_COMMIT}" \
 && UV_PYTHON_INSTALL_DIR=/opt/python uv sync --project /opt/hermes --frozen --extra mcp --python 3.14 \
 && chmod -R a+rX /opt/hermes /opt/python \
 && ln -s /opt/hermes/.venv/bin/hermes /usr/local/bin/hermes
ENV LANG=C.UTF-8 LC_ALL=C.UTF-8
WORKDIR /tmp
