# Production image for wethinkdigital (Next.js 16, output: 'standalone').
#
# Two stages:
#   builder — installs dependencies and runs `next build` with the full toolchain.
#   runner  — ships only the traced standalone server, static assets and public
#             files. Source, devDependencies and the 800+ MB of build-time
#             node_modules never reach the runtime image.
#
# Build context: repository root. No build args are required — the app reads
# its configuration (EMAIL_*) at runtime, not at build time.

# ---------------------------------------------------------------- builder ----
FROM node:22-bookworm-slim AS builder

WORKDIR /app

# Dependencies first so this layer survives source-only edits.
COPY package.json package-lock.json ./

# `npm ci --force` mirrors the install command OpenShip used before this
# Dockerfile (npm i --force): the React 19 / three / drei tree has peer
# dependency conflicts that only --force tolerates, and ci keeps the lockfile
# exact instead of re-resolving it on every build.
RUN npm ci --force --no-audit --no-fund

COPY . .

ENV NEXT_TELEMETRY_DISABLED=1
RUN npm run build

# ----------------------------------------------------------------- runner ----
FROM node:22-bookworm-slim AS runner

WORKDIR /app

ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1

# Next's standalone output self-contains server.js and the traced node_modules;
# static chunks and public/ sit beside it, not inside it.
COPY --from=builder /app/public ./public
COPY --from=builder /app/.next/standalone ./
COPY --from=builder /app/.next/static ./.next/static

# The standalone bundle has no `next` CLI and no .bin directory, so the
# package.json `start` script ("next start -p 3201") cannot run in this image.
# OpenShip launches the container with `sh -c "npm run start"` (its project
# start_command), so point that script at the standalone entrypoint. The
# repository's own package.json is untouched — local `npm run start` still
# works as before.
RUN node -e "const fs=require('node:fs');const p=JSON.parse(fs.readFileSync('package.json','utf8'));p.scripts={start:'node server.js'};fs.writeFileSync('package.json',JSON.stringify(p,null,2));"

EXPOSE 3201

CMD ["node", "server.js"]
