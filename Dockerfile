# Set default values for build arguments
ARG DEFRA_VERSION=3.2.12
ARG BASE_VERSION=26.14.0-alpine3.24
ARG NPM_VERSION=12.2.3

FROM node:$BASE_VERSION AS production

ARG BASE_VERSION
ARG DEFRA_VERSION
ARG NPM_VERSION

ENV NODE_ENV=production

# Set global npm dependencies to be stored under the node user directory
ENV NPM_CONFIG_PREFIX=/home/node/.npm-global
ENV PATH=$PATH:/home/node/.npm-global/bin
ENV NODE_EXTRA_CA_CERTS=/usr/local/share/ca-certificates/internal-ca.crt

# Upgrade the bundled npm CLI to a pinned version to clear vulnerabilities in the
# libraries npm ships with. Target /usr/local explicitly so the base image's own npm
# is replaced rather than a second copy installed under NPM_CONFIG_PREFIX.
# NPM_VERSION is kept current by the auto-update workflow.
#
# zlib is pinned above the base image's bundled 1.3.2-r1 to pick up the fix for
# CVE-2026-4738 (fixed in 1.4-r0). Remove once the base image itself bundles a
# fixed version.
#
# libcrypto3 and libssl3 are pinned above the base image's bundled 3.5.9-r0 to pick up
# the fixes for CVE-2026-95692, CVE-2026-107496, CVE-2026-95691, CVE-2026-88823 and
# CVE-2026-88822 (fixed in 3.5.9-r1). Remove once the base image bundles a fixed version.
# Add pinned versions for busybox and ssl_client for CVE-2026-124747, CVE-2026-38755 and 
# CVE-2026-38753
RUN apk add --no-cache 'busybox-binsh>=1.37.0-r32' 'busybox>=1.37.0-r32' ca-certificates \ 
   'libcrypto3>=3.5.9-r1' 'libssl3>=3.5.9-r1' 'ssl_client>=1.37.0-r32' tini 'zlib>=1.4' \  
    && npm install -g --ignore-scripts --prefix=/usr/local "npm@${NPM_VERSION}" \
    && npm cache clean --force

# Install Internal CA certificate for firewall and Zscaler proxy
COPY certificates/internal-ca.crt /usr/local/share/ca-certificates/internal-ca.crt
RUN chmod 644 /usr/local/share/ca-certificates/internal-ca.crt && update-ca-certificates

# We need a basic init process to handle signals and reap zombie processes, tini handles that
ENTRYPOINT ["/sbin/tini", "--"]

# Never run as root, default to the node user (created by the base Node image)
USER node

# Default workdir should be owned by the default user
WORKDIR /home/node

# Label images to aid searching
LABEL uk.gov.defra.node.node-version=$BASE_VERSION \
      uk.gov.defra.node.version=$DEFRA_VERSION \
      uk.gov.defra.node.repository=defradigital/node

FROM production AS development

ENV NODE_ENV=development

LABEL uk.gov.defra.node.repository=defradigital/node-development

# Install common dependencies not included in the base alpine image
USER root

# node-gyp is a common requirement for NPM packages.
RUN apk add --no-cache bash 'g++' git make 'python3'

USER node
