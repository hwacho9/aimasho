FROM node:22-bookworm-slim AS builder
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
COPY package.json package-lock.json ./
# npm's package CDN can occasionally return a transient 409 for an individual
# tarball. Retry the clean, lockfile-pinned install inside the same build step.
RUN for attempt in 1 2 3 4; do \
      npm ci && exit 0; \
      if [ "$attempt" -lt 4 ]; then sleep $((attempt * 5)); fi; \
    done; \
    exit 1
COPY . .
ENV AIMASHO_CLOUD_RUN=true
RUN npm run build

FROM node:22-bookworm-slim AS runner
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0 PORT=8080
COPY --from=builder --chown=node:node /app/.next/standalone ./
COPY --from=builder --chown=node:node /app/.next/static ./.next/static
COPY --from=builder --chown=node:node /app/public ./public
USER node
EXPOSE 8080
CMD ["node", "server.js"]
