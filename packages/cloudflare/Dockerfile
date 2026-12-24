FROM node:24-alpine

WORKDIR /app
COPY packages/lichess/package.json packages/lichess/package-lock.json packages/lichess/
RUN npm ci --omit=dev --no-audit --no-fund --prefix packages/lichess

COPY packages/lichess/src packages/lichess/src
COPY packages/lichess/build/t1n1-lichess packages/lichess/build/t1n1-lichess
COPY packages/cloudflare/container packages/cloudflare/container

ENV NODE_ENV=production \
    PORT=8080 \
    T1N1_CONFIG=/app/packages/cloudflare/container/config.yaml
USER node
EXPOSE 8080
CMD ["node", "packages/cloudflare/container/server.mjs"]
