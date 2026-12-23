# syntax=docker/dockerfile:1.7

ARG DEBIAN_VERSION=trixie-slim
ARG BITCOIN_VERSION=32.1
ARG GUIX_SIGS_COMMIT=93aacee89333de43a96e7d128baa84e737c41b0b

# Download and verification only; nothing from this stage except the verified
# release tree reaches the runtime image (no curl, gnupg or libsqlite3).
FROM --platform=$BUILDPLATFORM debian:${DEBIAN_VERSION} AS fetcher

ARG BITCOIN_VERSION
ARG GUIX_SIGS_COMMIT
ARG TARGETPLATFORM

RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates curl gnupg \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /build

# Replace with space/newline-separated primary key fingerprints of trusted builders
ENV TRUSTED_BUILDER_FPRS=""

COPY alpine/verify-signatures.sh /usr/local/bin/verify-signatures

RUN set -eu; \
  case "${TARGETPLATFORM}" in \
    linux/amd64) triplet=x86_64-linux-gnu ;; \
    linux/arm64) triplet=aarch64-linux-gnu ;; \
    linux/arm/v7) triplet=arm-linux-gnueabihf ;; \
    *) echo "Unsupported platform: ${TARGETPLATFORM}" >&2; exit 1 ;; \
  esac; \
  archive="bitcoin-${BITCOIN_VERSION}-${triplet}.tar.gz"; \
  GNUPGHOME="$(mktemp -d)"; \
  export GNUPGHOME; \
  curl -fsSLo keys.tar.gz "https://github.com/bitcoin-core/guix.sigs/archive/${GUIX_SIGS_COMMIT}.tar.gz"; \
  tar -xzf keys.tar.gz "guix.sigs-${GUIX_SIGS_COMMIT}/builder-keys"; \
  gpg --batch --import "guix.sigs-${GUIX_SIGS_COMMIT}/builder-keys"/*.gpg; \
  curl -fsSLO "https://bitcoincore.org/bin/bitcoin-core-${BITCOIN_VERSION}/SHA256SUMS"; \
  curl -fsSLO "https://bitcoincore.org/bin/bitcoin-core-${BITCOIN_VERSION}/SHA256SUMS.asc"; \
  curl -fsSLO "https://bitcoincore.org/bin/bitcoin-core-${BITCOIN_VERSION}/${archive}"; \
  gpg --batch --status-fd 1 --verify SHA256SUMS.asc SHA256SUMS > SHA256SUMS.status; \
  sh /usr/local/bin/verify-signatures SHA256SUMS.status; \
  grep -E "  ${archive}$" SHA256SUMS | sha256sum -c -; \
  mkdir -p /out/opt; \
  tar -xzf "${archive}" -C /out/opt; \
  rm -rf "/out/opt/bitcoin-${BITCOIN_VERSION}/bin/bitcoin-qt" \
    "/out/opt/bitcoin-${BITCOIN_VERSION}/libexec/bitcoin-gui" \
    "/out/opt/bitcoin-${BITCOIN_VERSION}/libexec/test_bitcoin"


FROM debian:${DEBIAN_VERSION}

ARG UID=101
ARG GID=101
ARG BITCOIN_VERSION

LABEL maintainer.0="João Fonseca (@joaopaulofonseca)" \
  maintainer.1="Pedro Branco (@pedrobranco)" \
  maintainer.2="Rui Marinho (@ruimarinho)"

ENV BITCOIN_VERSION=${BITCOIN_VERSION} \
  BITCOIN_DATA=/home/bitcoin/.bitcoin \
  PATH=/opt/bitcoin-${BITCOIN_VERSION}/bin:$PATH

# setpriv (util-linux, essential in Debian) replaces gosu, so the image ships no Go binaries.
RUN groupadd --gid ${GID} bitcoin \
  && useradd --create-home --no-log-init -u ${UID} -g ${GID} bitcoin \
  && apt-get update -y \
  && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* \
  && command -v setpriv

COPY --from=fetcher --chown=root:root /out/opt/ /opt/
COPY --chmod=755 docker-entrypoint.sh /entrypoint.sh

VOLUME ["/home/bitcoin/.bitcoin"]

EXPOSE 8332 8333 18332 18333 18443 18444 38333 38332

ENTRYPOINT ["/entrypoint.sh"]

RUN bitcoind -version | grep "Bitcoin Core daemon version v${BITCOIN_VERSION}"

CMD ["bitcoind"]
