# NJ Canvas AI Studio: frontend and backend in one Next.js standalone server.
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
# Optional, only during the move: unported /api routes fall through to the old FastAPI server.
ARG LEGACY_API_ORIGIN=
ENV LEGACY_API_ORIGIN=$LEGACY_API_ORIGIN NEXT_TELEMETRY_DISABLED=1
RUN npm run build

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production PORT=3000 HOSTNAME=0.0.0.0 NEXT_TELEMETRY_DISABLED=1 \
    STORAGE_DIR=/data/storage
RUN mkdir -p /data && chown node:node /data
# Generated HTML and uploads live in /data; the database is MySQL (set DATABASE_URL).
COPY --from=build --chown=node:node /app/.next/standalone ./
USER node
VOLUME /data
EXPOSE 3000
CMD ["node", "server.js"]
