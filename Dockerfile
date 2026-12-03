# Asset builder stage (venv, PlantUML, Draw.io, d2)
FROM doxtr/reactor-builder-assets:0.0.21 AS builder

# Dedicated fonts image — fonts are imported from here instead of the builder.
# Pin this tag to match your published fonts image.
FROM doxtr/reactor-builder-fonts:0.0.1 AS fonts

# ==========================================
# STAGE 2: Final Runtime Environment
# ==========================================
FROM ubuntu:26.04
LABEL maintainer="Jens Frey <jens.frey@coffeecrew.org>" Version="2026-12-03"

# Check for updates here: https://github.com/nvm-sh/nvm
ARG NVM_VER=v0.40.8

# Setup Environment Variables
ENV DEBIAN_FRONTEND=noninteractive \
    VIRTUAL_ENV=/opt/venv \
    PATH="/opt/venv/bin:/usr/local/bin:${PATH}" \
    TEXMFCACHE=/var/lib/texmf \
    LUAOTFLOAD_CACHE=/var/lib/texmf/luatex-cache \
    LC_ALL=C \
    NVM_DIR=/root/.nvm \
    DOXTR_RAG_BGE_M3_ONNX_DIR=/opt/models/bge-m3

COPY .bashrc /root/.bashrc
COPY default.template /etc/nginx/templates/default.template

# Install System and Runtime Dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl wget python3-minimal aria2 \
    graphviz imagemagick make git git-lfs \
    openjdk-25-jdk-headless plantuml python3-docutils \
    latexmk xindy lmodern texlive-full \
    texlive-fonts-extra texlive-fonts-recommended texlive-font-utils \
    ghostscript dvipng qpdf poppler-utils tikzit qtikz \
    nginx xvfb fontconfig ca-certificates \
    # Draw.io dependencies
    libgl1-mesa-dri libosmesa6 x11-xserver-utils \
    libgtk-3-0t64 libnss3 libxss1 libasound2t64 libgbm1 libx11-xcb1 \
    libxcomposite1 libxrandr2 libxdamage1 libxi6 libxtst6 \
    libglib2.0-0t64 libxext6 libxfixes3 libdrm2 libxshmfence1 \
    libpangocairo-1.0-0 fonts-liberation libgl1 libsecret-1-0 \
    libappindicator3-1 libnotify4 \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Copy compiled assets from Builder Stage
COPY --from=builder /opt/venv /opt/venv
COPY --from=builder /staging/plantuml.jar /usr/local/plantuml/plantuml.jar
COPY --from=builder /staging/drawio.deb /tmp/drawio.deb
COPY --from=builder /usr/local/bin/d2 /usr/local/bin/d2
# doxtr-rag: pre-baked bge-m3 ONNX weights (1024-dim, pinned revision)
COPY --from=builder /staging/models/bge-m3 /opt/models/bge-m3

# Hugo extended (static Go binary) + Dart Sass (standalone) for building and
# previewing Hugo sites, including SCSS themes.
COPY --from=builder /staging/hugo /usr/local/bin/hugo
COPY --from=builder /staging/dart-sass /opt/dart-sass
RUN ln -sf /opt/dart-sass/sass /usr/local/bin/sass


# Copy fonts from the dedicated fonts image
COPY --from=fonts /staging/fonts /usr/share/fonts/truetype/custom

# Install Draw.io
RUN apt-get update && apt-get install -y --no-install-recommends /tmp/drawio.deb && \
    apt-get clean && rm -f /tmp/drawio.deb && rm -rf /var/lib/apt/lists/*

# Install NVM, Node.js (LTS)
# We use a single RUN to ensure the environment setup is encapsulated
RUN curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VER}/install.sh | bash \
     && mkdir -p $NVM_DIR \
     && mkdir -p /usr/local/bin/{node,npm} \
     && . $NVM_DIR/nvm.sh \
     && nvm install --lts \
     && nvm use --lts \
     && npm install -g @mermaid-js/mermaid-cli \
     && ln -s $(dirname $(which node))/mmdc /usr/local/bin/mmdc \
     && ln -s $(which node) /usr/local/bin/node \
     && ln -s $(which npm) /usr/local/bin/npm

RUN apt-get update && apt-get install -y curl gnupg \
    && curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" > /etc/apt/sources.list.d/google-cloud-sdk.list \
    && apt-get update && apt-get install -y google-cloud-cli \
    && rm -rf /var/lib/apt/lists/*

# Pre-provision d2's Chromium (exact pinned revision) into the runtime image.
RUN printf 'x -> y\n' > /tmp/_warmup.d2; printf 'y\n' | d2 /tmp/_warmup.d2 /tmp/_warmup.png >/dev/null 2>&1 || true && rm -f /tmp/_warmup.png /tmp/_warmup.d2

# Final Configurations (PlantUML symlink, Font Cache & Headless Chrome Warmup)
# Run a one-time headless Chrome warmup after fc-cache so Chrome's bundled
# fontconfig pre-bakes *-le64.cache-12 into /var/cache/fontconfig (drops cold
# Chromium startup in CI from ~47s to <1s).
RUN export TERM=dumb && \
    ln -sf /usr/local/plantuml/plantuml.jar /usr/share/plantuml/plantuml.jar && \
    fc-cache -f && \
    CHROME_BIN="$(find /root/.cache/puppeteer/chrome -type f -name chrome -perm -111 2>/dev/null | sort -V -r | head -n 1)" && \
    if [ -n "${CHROME_BIN}" ]; then \
        CHROME_PROF="$(mktemp -d /tmp/chrome-fc-warmup-XXXXXX)" && \
        "${CHROME_BIN}" --headless=new --no-sandbox --disable-setuid-sandbox --disable-dev-shm-usage --disable-gpu --user-data-dir="${CHROME_PROF}" --dump-dom 'data:text/html,<p style="font-family:sans-serif,serif,monospace">warmup</p>' >/dev/null && \
        rm -rf "${CHROME_PROF}" /tmp/.com.google.Chrome.* /tmp/.org.chromium.Chromium.*; \
    else \
        echo "ERROR: Puppeteer Chrome binary not found under /root/.cache/puppeteer/chrome" >&2 && exit 1; \
    fi && \
    chmod -R a+rX /var/cache/fontconfig && \
    echo "Fontconfig cache summary:" && \
    find /var/cache/fontconfig -maxdepth 1 -name '*.cache-*' | sed 's/.*\.//' | sort | uniq -c && \
    luaotfload-tool --update --force && \
    mkdir -p /var/lib/texmf/luatex-cache && \
    chmod -R 777 /var/lib/texmf/luatex-cache

WORKDIR /workspaces
