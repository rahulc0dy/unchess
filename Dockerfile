# The online game server, built from source. Render builds this on every push
# (see render.yaml); locally: docker build -t unchess-server . && docker run -p 8787:8787 unchess-server
#
# Settings (environment): PORT, BIND, PROXIED=1 behind a TLS proxy such as
# Render's, or TLS_CERT + TLS_KEY to serve wss:// directly.

# Official Godot binary, checked against the release's published SHA-512.
FROM debian:bookworm-slim AS godot
ARG GODOT_VERSION=4.8-stable
ARG GODOT_SHA512=3b56f9fe8f0ea24c9af9ed820d6f7897664aef4aa0fba5fa8cfc2ed6022782bba1a7a1ca69b940e680b0e942b3e154c651db1609c9eb9c96f31f2fad8352193b
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/godot.zip "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip" \
 && echo "${GODOT_SHA512}  /tmp/godot.zip" | sha512sum -c - \
 && unzip -q /tmp/godot.zip -d /tmp/godot \
 && install -m 0555 "/tmp/godot/Godot_v${GODOT_VERSION}_linux.x86_64" /usr/local/bin/godot

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends libfontconfig1 \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --create-home --shell /usr/sbin/nologin chess
COPY --from=godot /usr/local/bin/godot /usr/local/bin/godot
COPY . /app
WORKDIR /app
# Build Godot's script class cache once; the running server only reads /app.
RUN godot --headless --path /app --import \
 && chmod -R a+rX,go-w /app
USER chess
ENV PORT=8787
EXPOSE 8787
CMD ["godot", "--headless", "--path", "/app", "--scene", "res://server/server_main.tscn"]
