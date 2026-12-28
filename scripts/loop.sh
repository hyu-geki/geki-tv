#!/bin/bash
# GEKI TV — loop 24h: toca os vídeos de /app/videos em sequência, sem parar,
# vídeos remotos (VIDEO_URLS, vários; ou VIDEO_URL, um só), e empurra via RTMP
# local para o Nginx gerar o HLS.
set -u

STREAM_KEY="${STREAM_KEY:-geki}"
VIDEO_DIR="${VIDEO_DIR:-/app/videos}"
VIDEO_URL="${VIDEO_URL:-}"
VIDEO_URLS="${VIDEO_URLS:-}"
# Marca d'água (logo transparente) no canto superior direito, igual canal de TV.
LOGO_FILE="${LOGO_FILE:-/app/logo-geki.png}"
RTMP_URL="rtmp://127.0.0.1:1935/live/${STREAM_KEY}"
LIST_FILE="/tmp/geki-playlist.txt"

build_list() {
  : > "$LIST_FILE"
  # Ordem alfabética = ordem da programação. Nomeie 01-..., 02-... para controlar.
  find "$VIDEO_DIR" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.webm' \) \
    | sort | while IFS= read -r f; do
      printf "file '%s'\n" "$(echo "$f" | sed "s/'/'\\\\''/g")" >> "$LIST_FILE"
    done
}

build_url_list() {
  : > "$LIST_FILE"
  # VIDEO_URLS: URLs separadas por vírgula ou quebra de linha, na ordem da grade.
  printf '%s\n' "$VIDEO_URLS" | tr ',' '\n' | while IFS= read -r u; do
    u="$(printf '%s' "$u" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [ -n "$u" ] && printf "file '%s'\n" "$(printf '%s' "$u" | sed "s/'/'\\\\''/g")" >> "$LIST_FILE"
  done
}

while true; do
  if [ -n "$VIDEO_URLS" ]; then
    # Vários vídeos remotos em sequência, loop infinito da grade inteira.
    build_url_list
    if [ -s "$LIST_FILE" ]; then
      echo "[geki-loop] Vídeos remotos (VIDEO_URLS):"
      cat "$LIST_FILE"
      INPUT_ARGS=(-re -stream_loop -1 -protocol_whitelist file,http,https,tcp,tls,crypto -f concat -safe 0 -i "$LIST_FILE")
    else
      echo "[geki-loop] VIDEO_URLS vazia após limpeza — aguardando 30s..."
      sleep 30; continue
    fi
  elif [ -n "$VIDEO_URL" ]; then
    # Vídeo remoto (link direto MP4, ex.: Google Drive): toca esse único
    # vídeo em loop infinito, sem precisar guardar o arquivo no servidor.
    echo "[geki-loop] Vídeo remoto (VIDEO_URL): $VIDEO_URL"
    INPUT_ARGS=(-re -stream_loop -1 -i "$VIDEO_URL")
  else
    build_list
    if [ ! -s "$LIST_FILE" ]; then
      echo "[geki-loop] Nenhum vídeo em $VIDEO_DIR — aguardando 30s..."
      sleep 30
      continue
    fi

    echo "[geki-loop] Programação:"
    cat "$LIST_FILE"
    INPUT_ARGS=(-re -stream_loop -1 -f concat -safe 0 -i "$LIST_FILE")
  fi

  echo "[geki-loop] Transmitindo para $RTMP_URL"

  # -re = velocidade real (igual TV). Reencoda para 720p p/ padronizar os vídeos.
  # Marca d'água: logo transparente de 140px no canto superior direito,
  # com leve transparência (85% de opacidade), igual canal de TV.
  if [ -f "$LOGO_FILE" ]; then
    LOGO_ARGS=(-loop 1 -framerate 30 -i "$LOGO_FILE")
    FILTER="[0:v]scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,fps=30[base];[1:v]scale=140:-1,format=rgba,colorchannelmixer=aa=0.85[logo];[base][logo]overlay=W-w-24:24,format=yuv420p[v]"
  else
    echo "[geki-loop] Logo não encontrada em $LOGO_FILE — transmitindo sem marca d'água"
    LOGO_ARGS=()
    FILTER="[0:v]scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,fps=30,format=yuv420p[v]"
  fi

  ffmpeg -hide_banner -loglevel warning \
    "${INPUT_ARGS[@]}" \
    "${LOGO_ARGS[@]}" \
    -filter_complex "$FILTER" \
    -map "[v]" -map "0:a?" \
    -c:v libx264 -preset veryfast -b:v 2500k -maxrate 2500k -bufsize 5000k \
    -g 60 -keyint_min 60 -sc_threshold 0 \
    -c:a aac -b:a 128k -ar 44100 -ac 2 \
    -f flv "$RTMP_URL"

  echo "[geki-loop] ffmpeg parou, reiniciando em 5s..."
  sleep 5
done
