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

# node_modules and source are owned by root and read-only to the app user.
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

# The official image ships an unprivileged "node" user (uid 1000).
USER node

EXPOSE 3000
CMD ["node", "src/server.js"]
