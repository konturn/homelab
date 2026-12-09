# Build stage
FROM golang:1.27.5-alpine@sha256:373193bcdbf03ded14f4fce730caddd5fd877bebf719d7829c50a75589e45c8d AS builder

WORKDIR /app

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o jit-proxy .

# Runtime: distroless static, non-root (uid 65532), CA certificates only.
# No shell; the healthcheck is the binary itself (jit-proxy -healthcheck).
FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab

COPY --from=builder /app/jit-proxy /usr/local/bin/jit-proxy

USER 65532:65532
EXPOSE 8090 8091

ENTRYPOINT ["/usr/local/bin/jit-proxy"]
