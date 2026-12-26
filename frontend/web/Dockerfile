# ==============================
# Stage 1: Build React application
# ==============================
FROM node:22-alpine AS build

WORKDIR /app

COPY package.json package-lock.json ./

RUN npm ci

COPY . .

# VITE_API_URL: API origin baked into the bundle (https only). Empty = same-origin gateway.
ARG VITE_API_URL=
ARG VITE_BASE_PATH=/web/

RUN npm run build

# ==============================
# Stage 2: Serve production files
# ==============================
FROM nginx:stable-alpine AS runtime

# Refresh Alpine packages in the final runtime image so patched OS packages
# (including security fixes for zlib and busybox) are included in releases.
RUN apk upgrade --no-cache

# nginx renders templates with envsubst at start-up (only variables that are defined are substituted).
ENV API_CONNECT_SRC="" LIVEKIT_CONNECT_SRC=""
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY docker/security-headers.conf /etc/nginx/snippets/security-headers.conf.template
RUN mkdir -p /etc/nginx/snippets
COPY docker/render-snippets.sh /docker-entrypoint.d/40-render-snippets.sh
RUN chmod +x /docker-entrypoint.d/40-render-snippets.sh

COPY --from=build /app/dist /usr/share/nginx/html

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
