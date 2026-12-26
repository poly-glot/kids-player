FROM denoland/deno:bin-2.9.10 AS deno

FROM ubuntu:noble
ARG TARGETARCH
ARG YT_DLP_VERSION=2026.12.12
WORKDIR /release
ADD https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/SHA2-256SUMS \
    https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/yt-dlp_linux \
    https://github.com/yt-dlp/yt-dlp/releases/download/${YT_DLP_VERSION}/yt-dlp_linux_aarch64 ./
RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && sha256sum --check --ignore-missing SHA2-256SUMS \
    && install -D --mode=755 "yt-dlp_linux$([ "$TARGETARCH" = arm64 ] && echo _aarch64)" /opt/yt-dlp/yt-dlp \
    && rm -r /release
COPY --from=deno /deno /usr/local/bin/deno
ENV PATH=/opt/yt-dlp:$PATH
VOLUME /opt/yt-dlp
WORKDIR /downloads
ENTRYPOINT ["yt-dlp", "--format", "bv*[vcodec^=avc1][height<=1080]+ba[ext=m4a]/b[ext=mp4][vcodec^=avc1]", "--merge-output-format", "mp4", "--no-playlist", "--output", "%(title)s.%(ext)s"]
