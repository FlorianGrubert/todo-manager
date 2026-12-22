# FG To-Do-Manager – container image
# Build:  docker build -t fg-todo-manager .
# Usage with PostgreSQL: see docker-compose.yml and README.md
#
# Optional build secrets, only mounted during "npm ci" and never stored in the image:
#   npmrc     npm configuration for a private registry (e.g. Nexus);
#             without it, the public npm registry is used
#   extra_ca  additional trusted CA certificates (PEM), e.g. of a company CA;
#             without it, Node.js only prints a warning that the file is missing

# Base image pinned by version and digest; update both together.
ARG NODE_IMAGE=node:24.24.0-bookworm-slim@sha256:115c0283a4266dd3efe6c0cd3841738842d8fd66fb8b4fd2eebbaee2ff7d27b8

# ---------- Build stage: compile shared, server and web ----------
FROM ${NODE_IMAGE} AS build
WORKDIR /app

COPY package.json package-lock.json ./
COPY shared/package.json shared/
COPY server/package.json server/
COPY web/package.json web/
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc \
    --mount=type=secret,id=extra_ca,target=/run/secrets/extra_ca.pem \
    NODE_EXTRA_CA_CERTS=/run/secrets/extra_ca.pem \
    npm ci --no-audit --no-fund

COPY tsconfig.base.json ./
COPY shared/ shared/
COPY server/ server/
COPY web/ web/
RUN npm run build

# ---------- Dependency stage: production dependencies only ----------
FROM ${NODE_IMAGE} AS deps
WORKDIR /app
COPY package.json package-lock.json ./
COPY shared/package.json shared/
COPY server/package.json server/
COPY web/package.json web/
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc \
    --mount=type=secret,id=extra_ca,target=/run/secrets/extra_ca.pem \
    NODE_EXTRA_CA_CERTS=/run/secrets/extra_ca.pem \
    npm ci --omit=dev --no-audit --no-fund \
 && npm cache clean --force

# ---------- Runtime stage ----------
FROM ${NODE_IMAGE} AS runtime
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=3000 \
    SQLITE_FILE=/app/data/todo-manager.db
WORKDIR /app

COPY --from=deps --chown=root:root /app/node_modules ./node_modules
COPY --chown=root:root package.json ./
COPY --chown=root:root shared/package.json shared/
COPY --chown=root:root server/package.json server/
COPY --chown=root:root web/package.json web/
COPY --from=build --chown=root:root /app/shared/dist shared/dist
COPY --from=build --chown=root:root /app/server/dist server/dist
COPY --from=build --chown=root:root /app/web/dist web/dist

# Application files belong to root and are read-only for the app user;
# only the data directory (SQLite) is writable.
RUN mkdir -p /app/data && chown node:node /app/data
VOLUME ["/app/data"]

USER node
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

# The schema is migrated automatically on start.
CMD ["node", "server/dist/index.js"]
