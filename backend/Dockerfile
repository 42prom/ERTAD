FROM node:24-bookworm-slim@sha256:57701ab7c5e907b8a28c043c4ae5dad66156fc2016bc05602f07d688cf2c0202 AS build
WORKDIR /app
COPY package.json package-lock.json ./
COPY backend/package.json backend/package.json
COPY admin/package.json admin/package.json
RUN npm ci --workspace @ertad/backend --include-workspace-root --ignore-scripts
COPY backend backend
COPY scripts/build-api.mjs scripts/build-api.mjs
RUN npm run build --workspace @ertad/backend && npm prune --omit=dev --workspace @ertad/backend --include-workspace-root --ignore-scripts && mkdir -p /app/backend/node_modules

FROM node:24-bookworm-slim@sha256:57701ab7c5e907b8a28c043c4ae5dad66156fc2016bc05602f07d688cf2c0202 AS runtime
ENV NODE_ENV=development
WORKDIR /app
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/backend/node_modules ./backend/node_modules
COPY --from=build --chown=node:node /app/backend/dist ./backend/dist
COPY --from=build --chown=node:node /app/backend/db ./backend/db
COPY --from=build --chown=node:node /app/backend/package.json ./backend/package.json
USER node
EXPOSE 13000
CMD ["node", "backend/dist/index.js"]
