ARG NODE_VERSION
ARG PLAYWRIGHT_VERSION

FROM node:${NODE_VERSION}-bookworm-slim AS node

FROM mcr.microsoft.com/playwright:v${PLAYWRIGHT_VERSION}-noble
ARG NODE_VERSION
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -sf ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -sf ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
    && node --version | grep "^v${NODE_VERSION}\." && npm --version
