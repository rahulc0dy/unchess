# The online game server in a small container.
# 1. Export the server on your computer (no downloads happen inside Docker):
#      godot --headless --path . --export-release "Linux Server" build/server/chess-server.x86_64
# 2. Build and run from the project folder:
#      docker build -f server/Dockerfile -t chess-server .
#      docker run -p 8787:8787 chess-server
# Behind a TLS proxy (Render, Caddy) set PROXIED=1. To serve wss:// directly,
# mount the certificate and set TLS_CERT and TLS_KEY to the PEM file paths.
FROM debian:bookworm-slim
RUN useradd --system --create-home --shell /usr/sbin/nologin chess
COPY --chmod=0555 build/server/chess-server.x86_64 /app/chess-server
USER chess
ENV PORT=8787
EXPOSE 8787
CMD ["/app/chess-server", "--headless"]
