# ==============================
# Stage 1: Build Flutter Web
# ==============================
FROM ubuntu:24.04 AS build

ARG FLUTTER_VERSION=3.50.1

ENV DEBIAN_FRONTEND=noninteractive
ENV PATH="/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:${PATH}"

# Install Flutter build dependencies
RUN apt-get update && apt-get install -y \
    ca-certificates \
    curl \
    git \
    unzip \
    xz-utils \
    zip \
    libglu1-mesa \
    && rm -rf /var/lib/apt/lists/*

# Install the required Flutter SDK version
RUN git clone \
    --depth 1 \
    --branch ${FLUTTER_VERSION} \
    https://github.com/flutter/flutter.git \
    /opt/flutter

RUN git config --global --add safe.directory /opt/flutter

# Prepare Flutter for web builds
RUN flutter config --enable-web \
    && flutter precache --web \
    && flutter --version

WORKDIR /app

# Restore project dependencies
COPY pubspec.yaml pubspec.lock ./

RUN flutter pub get --enforce-lockfile

# Copy application source
COPY . .

# Same-origin backend configuration
ARG API_BASE_URL=/api
ARG APP_ENV=production
# The meeting screens (Meeting AI, requirements, open questions, live help) stay hidden until the
# backend's meeting contract is enabled too (SYNTRACE_ENABLE_MEETING_CONTRACT).
ARG ENABLE_MEETING_CONTRACT=false
# Optional public HTTPS origin of the guest page. The client adds /web/meeting/join.
ARG PUBLIC_REACT_URL=

# Build production web application
RUN flutter build web \
    --release \
    --no-pub \
    --dart-define=APP_ENV=${APP_ENV} \
    --dart-define="PUBLIC_REACT_URL=${PUBLIC_REACT_URL}" \
    --dart-define=API_BASE_URL=${API_BASE_URL} \
    --dart-define=ENABLE_MEETING_CONTRACT=${ENABLE_MEETING_CONTRACT}

# ==============================
# Stage 2: Serve Flutter Web
# ==============================
FROM nginx:stable-alpine AS runtime

# Refresh Alpine security updates on each release; do not reuse a stale
# package upgrade layer. The release scanner still verifies the final image.
ARG SECURITY_REFRESH=local
RUN echo "Refreshing runtime packages for $SECURITY_REFRESH" && apk upgrade --no-cache

COPY nginx.conf /etc/nginx/conf.d/default.conf

COPY --from=build /app/build/web /usr/share/nginx/html

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]