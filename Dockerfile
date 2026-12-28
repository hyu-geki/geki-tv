# GEKI TV — Nginx + módulo RTMP + ffmpeg (loop 24h) em um container só
FROM alpine:3.20

RUN apk add --no-cache nginx nginx-mod-rtmp ffmpeg bash gettext curl python3

WORKDIR /app

COPY nginx.conf.template /app/nginx.conf.template
COPY scripts/entrypoint.sh /app/entrypoint.sh
COPY scripts/loop.sh /app/loop.sh
COPY scripts/generate_epg.py /app/generate_epg.py
COPY epg/ /app/epg/
# Logo transparente: marca d'água do loop (public/ já leva a cópia p/ o site)
COPY logo-geki.png /app/logo-geki.png
COPY public/ /app/public/
COPY playlist.m3u /app/public/playlist.m3u
# Vídeos originais do canal (coloque os .mp4 em videos/ antes do deploy)
COPY videos/ /app/videos/

RUN chmod +x /app/entrypoint.sh /app/loop.sh \
    && mkdir -p /tmp/hls /run/nginx \
    && chown -R nginx:nginx /tmp/hls /app/public 2>/dev/null || true

# 1935 = RTMP (entrada), 8080 = HTTP/HLS (o Railway usa a variável PORT)
EXPOSE 1935 8080

HEALTHCHECK --interval=30s --timeout=5s --retries=3 \
  CMD curl -fs "http://127.0.0.1:${PORT:-8080}/healthz" || exit 1

ENTRYPOINT ["/app/entrypoint.sh"]
