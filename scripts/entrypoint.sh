#!/bin/bash
set -eu

export PORT="${PORT:-8080}"
export STREAM_KEY="${STREAM_KEY:-geki}"
mkdir -p /tmp/hls /run/nginx

# Gera a config final do Nginx com a porta do Railway
envsubst '${PORT}' < /app/nginx.conf.template > /etc/nginx/nginx.conf

# Se PUBLIC_URL estiver definida, gera a playlist IPTV já com o link certo
# (canal + EPG; o tvg-id="geki" casa com o canal do epg.xml)
if [ -n "${PUBLIC_URL:-}" ]; then
  PUBLIC_URL="${PUBLIC_URL%/}"
  cat > /app/public/playlist.m3u <<EOF
#EXTM3U url-tvg="${PUBLIC_URL}/epg.xml" x-tvg-url="${PUBLIC_URL}/epg.xml"
#EXTINF:-1 tvg-id="geki" tvg-name="GEKI" tvg-logo="${PUBLIC_URL}/logo-geki.jpg" group-title="Animação",GEKI ゲキ
${PUBLIC_URL}/hls/${STREAM_KEY}.m3u8
EOF
  echo "[geki] playlist.m3u gerada para ${PUBLIC_URL}"
fi

# Gera o EPG (guia de programação XMLTV) a partir de epg/grade.json
# e regenera 1x por dia para as datas nunca ficarem velhas
python3 /app/generate_epg.py || echo "[geki] aviso: falha ao gerar epg.xml"
( while true; do sleep 86400; python3 /app/generate_epg.py || true; done ) &

echo "[geki] HTTP/HLS na porta ${PORT} | RTMP na 1935 | chave: ${STREAM_KEY}"
echo "[geki] Link do canal: /hls/${STREAM_KEY}.m3u8"

# Loop de vídeos em segundo plano (desative com LOOP_ENABLED=0 p/ transmitir via OBS)
if [ "${LOOP_ENABLED:-1}" = "1" ]; then
  # Espera o Nginx subir antes do ffmpeg tentar conectar
  ( sleep 3; exec /app/loop.sh ) &
fi

exec nginx -c /etc/nginx/nginx.conf -g 'daemon off;'
