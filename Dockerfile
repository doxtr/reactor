ARG BUILDER_IMAGE=doxtr/reactor-builder-assets:0.0.27
ARG FONTS_IMAGE=doxtr/reactor-builder-fonts:0.0.1
ARG BASE_IMAGE=ubuntu:26.04

# Asset builder stage (venv, PlantUML, Draw.io, d2)
FROM ${BUILDER_IMAGE} AS builder

# Dedicated fonts image — fonts are imported from here instead of the builder.
# Pin this tag to match your published fonts image.
FROM ${FONTS_IMAGE} AS fonts

# ==========================================
# STAGE 2: Final Runtime Environment
# ==========================================
FROM ${BASE_IMAGE}
LABEL maintainer="Jens Frey <jens.frey@coffeecrew.org>" Version="2026-12-10"

ARG APT_MIRROR=""
ARG APT_SECURITY_MIRROR=""
ARG APT_PROXY=""

# Check for updates here: https://github.com/nvm-sh/nvm
ARG NVM_VER=v0.41.0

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
RUN set -eu; \
    _apt_configured=0; \
    _apt_host() { printf '%s' "$1" | sed -E 's#^[a-zA-Z]+://##; s#/.*$##; s#^.*@##; s#^\[##; s#\](:[0-9]+)?$##; s#:[0-9]+$##'; }; \
    if [ -n "${APT_MIRROR:-}" ]; then \
      _m="${APT_MIRROR%/}"; _s="${APT_SECURITY_MIRROR:-}"; _s="${_s%/}"; \
      if [ -f /etc/apt/sources.list.d/ubuntu.sources ]; then \
        cp /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/.ubuntu.sources.orig; \
        awk -v mirror="$_m" -v sec="$_s" 'function flush(n,i,is_sec,l){if(buf=="")return; n=split(buf,l,"\n"); is_sec=0; for(i=1;i<=n;i++){if(l[i]~/^Suites:.*-security([ \t]|$)/)is_sec=1} for(i=1;i<=n;i++){if(l[i]~/^URIs:[ \t]*/){if(is_sec && sec!=""){l[i]="URIs: " sec "/"} else if(!is_sec){l[i]="URIs: " mirror "/"}} print l[i]} buf=""} /^[ \t]*$/{flush(); print $0; next} {buf=(buf==""?$0:buf "\n" $0)} END{flush()}' \
          /etc/apt/sources.list.d/.ubuntu.sources.orig > /etc/apt/sources.list.d/ubuntu.sources; \
      fi; \
      if [ -f /etc/apt/sources.list ]; then \
        cp /etc/apt/sources.list /etc/apt/.sources.list.orig; \
        awk -v mirror="$_m" -v sec="$_s" '/^[ \t]*deb(-src)?[ \t]+/{is_sec=($0~/-security([ \t]|$)/); t=""; if(is_sec && sec!="") t=sec "/"; else if(!is_sec) t=mirror "/"; if(t!=""){for(i=1;i<=NF;i++){if($i~/^https?:\/\//){$i=t; break}}}} {print}' \
          /etc/apt/.sources.list.orig > /etc/apt/sources.list; \
      fi; \
      _hm="$(_apt_host "$_m")"; \
      { \
        printf 'Acquire::http::Proxy::%s "DIRECT";\n' "$_hm"; \
        printf 'Acquire::https::Proxy::%s "DIRECT";\n' "$_hm"; \
        case "$_m" in https://*) printf 'Acquire::https::%s::Verify-Peer "false";\nAcquire::https::%s::Verify-Host "false";\n' "$_hm" "$_hm" ;; esac; \
        if [ -n "$_s" ]; then \
          _hs="$(_apt_host "$_s")"; \
          if [ "$_hs" != "$_hm" ]; then \
            printf 'Acquire::http::Proxy::%s "DIRECT";\n' "$_hs"; \
            printf 'Acquire::https::Proxy::%s "DIRECT";\n' "$_hs"; \
          fi; \
          case "$_s" in https://*) if [ "$_hs" != "$_hm" ] || [ "${_m#https://}" = "$_m" ]; then printf 'Acquire::https::%s::Verify-Peer "false";\nAcquire::https::%s::Verify-Host "false";\n' "$_hs" "$_hs"; fi ;; esac; \
        fi; \
      } > /etc/apt/apt.conf.d/99doxtr-local-apt; \
      _apt_configured=1; \
    elif [ -n "${APT_PROXY:-}" ]; then \
      { \
        printf 'Acquire::http::Proxy "%s";\n' "${APT_PROXY}"; \
        printf 'Acquire::https::Proxy "%s";\n' "${HTTPS_PROXY:-DIRECT}"; \
      } > /etc/apt/apt.conf.d/99doxtr-local-apt; \
      _apt_configured=1; \
    fi; \
    if [ "$_apt_configured" -eq 1 ]; then \
      if ! apt-get update -o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 -o Acquire::Retries=1; then \
        echo "WARNING: Local APT config failed in container; falling back to upstream mirrors" >&2; \
        if [ -f /etc/apt/sources.list.d/.ubuntu.sources.orig ]; then mv /etc/apt/sources.list.d/.ubuntu.sources.orig /etc/apt/sources.list.d/ubuntu.sources; fi; \
        if [ -f /etc/apt/.sources.list.orig ]; then mv /etc/apt/.sources.list.orig /etc/apt/sources.list; fi; \
        rm -f /etc/apt/apt.conf.d/99doxtr-local-apt; \
        apt-get update; \
      fi; \
    else \
      apt-get update; \
    fi; \
    apt-get install -y --no-install-recommends \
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
    && ([ -f /etc/apt/sources.list.d/.ubuntu.sources.orig ] && mv /etc/apt/sources.list.d/.ubuntu.sources.orig /etc/apt/sources.list.d/ubuntu.sources || true) \
    && ([ -f /etc/apt/.sources.list.orig ] && mv /etc/apt/.sources.list.orig /etc/apt/sources.list || true) \
    && rm -f /etc/apt/apt.conf.d/99doxtr-local-apt \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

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
