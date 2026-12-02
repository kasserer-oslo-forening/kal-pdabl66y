# Brev-lytteren: bare Node fra Alpine (virker på 32-bit Pi/armv7, aarch64 og amd64)
FROM alpine:3.20
RUN apk add --no-cache nodejs ca-certificates
WORKDIR /app
COPY lytter.mjs /app/lytter.mjs
CMD ["node", "/app/lytter.mjs"]
