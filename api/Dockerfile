# The Uncastle accounts service. Render builds this on every push (see
# render.yaml); locally: docker build -t uncastle-api ./api
#
# Settings (environment): DATABASE_URL, GOOGLE_WEB_CLIENT_ID, TICKET_SECRET
# (64 hex characters), PORT, TRUSTED_PROXY_HOPS (1 behind Render's proxy).
FROM golang:1.27-bookworm AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download && go mod verify
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags=-s -o /out/api ./cmd/api

# No shell, no package manager: just the binary, run as a non-root user.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/api /api
USER nonroot
EXPOSE 8080
CMD ["/api"]
