FROM swift:6.2-noble AS build
WORKDIR /build
COPY Package.swift Package.resolved ./
RUN swift package resolve
COPY Sources Sources
COPY Tests Tests
RUN swift build --configuration release --product PlayerServer --static-swift-stdlib \
    && cp "$(swift build --configuration release --show-bin-path)/PlayerServer" /PlayerServer

FROM ubuntu:noble AS yt-dlp
ARG TARGETARCH
ARG YT_DLP_VERSION=2026.12.12
WORKDIR /release
ADD https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/SHA2-256SUMS \
    https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/yt-dlp_linux \
    https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/yt-dlp_linux_aarch64 ./
RUN sha256sum --check --ignore-missing SHA2-256SUMS \
    && install --mode=755 "yt-dlp_linux$([ "$TARGETARCH" = arm64 ] && echo _aarch64)" /yt-dlp

FROM denoland/deno:bin-2.9.10 AS deno

FROM ubuntu:noble
RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates curl ffmpeg tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --home-dir /app --uid 10001 player \
    && install --directory --owner=player --group=player /data
WORKDIR /app
COPY --from=deno /deno /usr/local/bin/deno
COPY --from=yt-dlp /yt-dlp /usr/local/bin/yt-dlp
COPY --from=build /PlayerServer ./PlayerServer
COPY Public Public
ENV DATA_DIR=/data
USER player
VOLUME /data
EXPOSE 9330
HEALTHCHECK --interval=30s --timeout=3s CMD curl --fail --silent "http://127.0.0.1:${PORT:-9330}/health"
ENTRYPOINT ["./PlayerServer"]
CMD ["serve", "--env", "production"]
