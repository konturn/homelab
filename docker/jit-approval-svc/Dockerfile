# Build stage
FROM golang:1.27.5-alpine@sha256:5f45016684b61f62471a0fb44e9f5db16a4583df2cd2897c8e601123415c124d AS builder

WORKDIR /app

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o jit-approval-svc .

# Runtime stage
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

RUN apk add --no-cache ca-certificates tzdata

RUN adduser -D -u 1000 svc
USER svc

COPY --from=builder /app/jit-approval-svc /usr/local/bin/jit-approval-svc

EXPOSE 8080

ENTRYPOINT ["jit-approval-svc"]
