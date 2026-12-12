# kenverse — satu Dockerfile, banyak target: daemon (artefak), migrate, web, gateway.
# Hemat disk: gateway dibundel jadi satu file; migrate hanya membawa prisma + hash-wasm.
FROM node:20-bookworm-slim AS base
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app

# ───────── daemon Go (dibangun di Docker; host tidak perlu Go) ─────────
# Bila build/tes daemon gagal, panel tetap terbangun; penanda FAILED dibaca `kenverse doctor`.
FROM golang:1.22-alpine AS daemon
WORKDIR /src
COPY daemon/ ./
RUN mkdir -p /out && ( set -e; \
      export CGO_ENABLED=0; \
      go vet ./... ; \
      go test ./... ; \
      for a in amd64 arm64; do \
        GOOS=linux GOARCH=$a go build -trimpath -ldflags "-s -w" -o /out/kenverse-daemon-linux-$a ./cmd/kenverse-daemon ; \
      done ) > /out/build.log 2>&1 \
    || ( echo FAILED > /out/FAILED; echo '=== BUILD DAEMON GAGAL ==='; cat /out/build.log )

# ───────── migrate + alat (prisma db push, create-admin, seed) ─────────
FROM base AS migrate
COPY deploy/tools/package.json ./package.json
RUN npm install --omit=dev --no-audit --no-fund --loglevel=error && npm cache clean --force
COPY packages/db/prisma ./prisma
COPY apps/web/scripts ./scripts
RUN npx prisma generate --schema prisma/schema.prisma && chown -R node:node /app
USER node
CMD ["npx", "prisma", "db", "push", "--schema", "prisma/schema.prisma", "--skip-generate"]

# ───────── dependensi + build web & gateway ─────────
FROM base AS deps
COPY package.json package-lock.json* ./
COPY apps/web/package.json apps/web/
COPY apps/gateway/package.json apps/gateway/
COPY packages/db/package.json packages/db/
RUN npm install --no-audit --no-fund --loglevel=error

FROM deps AS build
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=2048
RUN npx prisma generate --schema packages/db/prisma/schema.prisma
RUN npm run build -w apps/web
RUN npm run build -w apps/gateway

# ───────── web ─────────
FROM base AS web
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=512 PORT=3000 HOSTNAME=0.0.0.0
COPY --from=build --chown=node:node /app/apps/web/.next/standalone ./
COPY --from=build --chown=node:node /app/apps/web/.next/static ./apps/web/.next/static
COPY --from=build --chown=node:node /app/apps/web/public ./apps/web/public
COPY --from=build --chown=node:node /app/node_modules/.prisma ./node_modules/.prisma
COPY --from=build --chown=node:node /app/node_modules/@prisma/client ./node_modules/@prisma/client
COPY --from=daemon --chown=node:node /out /app/daemon-bin
USER node
EXPOSE 3000
CMD ["node", "apps/web/server.js"]

# ───────── gateway (satu file hasil bundel) ─────────
FROM node:20-bookworm-slim AS gateway
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build --chown=node:node /app/apps/gateway/dist/index.mjs ./index.mjs
USER node
EXPOSE 4000
CMD ["node", "index.mjs"]
