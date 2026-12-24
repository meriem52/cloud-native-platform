# syntax=docker/dockerfile:1.7
FROM node:22-alpine AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
RUN npm run build

FROM nginxinc/nginx-unprivileged:1.29-alpine
# Correctifs Alpine publiés après l'image de base (busybox, zlib…), puis retour à un UID non root.
USER root
# hadolint ignore=DL3017
RUN apk upgrade --no-cache
LABEL org.opencontainers.image.source="https://github.com/meriem52/cloud-native-platform" \
      org.opencontainers.image.title="web" \
      org.opencontainers.image.licenses="MIT"
COPY nginx.conf /etc/nginx/nginx.conf
COPY --from=build /src/dist /usr/share/nginx/html
# Pas de script d'entrée (il écrit dans /etc/nginx) : la racine reste en lecture seule.
ENTRYPOINT ["nginx", "-g", "daemon off;"]
USER 10001:10001
EXPOSE 8080
