FROM node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*
RUN npm install -g --no-fund --no-audit @anthropic-ai/claude-code@2.1.351 @openai/codex@0.178.0 \
    && claude --version && codex --version && npm cache clean --force
# Official Antigravity CLI release manifests for Linux, version 1.6.1.
RUN set -eu; case "$(dpkg --print-architecture)" in \
    amd64) name=linux-x64/cli_linux_x64; hash=30b9f46b8d3574f6b264ea4599d98ef026e32b46e0bcb1605221d8e2796968adf7ab5e5fafefde73719bca5fc3cc481fdc2716061d0463c76961533e3ebcf2c0 ;; \
    arm64) name=linux-arm/cli_linux_arm64; hash=285b61051acd1d6ff45caf837e7ec8c967fd19ebaae3f9f497f1e1518d90c7eed0cff59a5d210d59f52488655868e405f4fef4cd3d9c9908cd7288edf75cd474 ;; \
    *) exit 1 ;; esac; \
    curl -fsSL --retry 3 "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.1-5833254750781440/$name.tar.gz" -o /tmp/agy.tgz; \
    echo "$hash  /tmp/agy.tgz" | sha512sum -c -; \
    tar -xzf /tmp/agy.tgz -C /tmp; \
    install -m755 /tmp/antigravity /usr/local/bin/agy; rm /tmp/antigravity /tmp/agy.tgz; agy --version
COPY package.json package-lock.json ./
RUN npm ci --no-fund --no-audit --omit=dev --omit=optional --ignore-scripts && npm cache clean --force
COPY *.js *.html *.css ./
ENV HOME=/data/home RITMO_CONFIG=/data/config.json RITMO_DB=/data/ritmo.sqlite RITMO_BIND=0.0.0.0
USER node
CMD ["node", "main.js"]
