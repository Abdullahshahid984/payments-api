# syntax=docker/dockerfile:1

# ---- deps: install production dependencies only ----
FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

# ---- runtime ----
FROM node:22-alpine
ENV NODE_ENV=production
WORKDIR /app

# The app starts with plain `node`, so the runtime image does not need npm, npx,
# corepack or yarn. They bundle their own dependencies (brace-expansion, pacote,
# sigstore and so on) that vulnerability scanners flag, and removing them also
# means nobody can install packages inside a running container.
RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx \
    /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg /opt/yarn-*

# node_modules and source are owned by root and read-only to the app user.
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

# The official image ships an unprivileged "node" user (uid 1000).
USER node

EXPOSE 3000
CMD ["node", "src/server.js"]
