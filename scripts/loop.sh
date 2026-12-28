#!/bin/bash
# GEKI TV — loop 24h: toca cada vídeo separadamente, um depois do outro,
# repetindo sem parar, e empurra via RTMP local para o Nginx gerar o HLS.
# Fontes, nesta ordem: VIDEO_URLS (várias URLs remotas), VIDEO_URL (uma),
# ou arquivos locais de /app/videos.
# Sem concat: um ffmpeg por vídeo. O concat com URLs remotas do Drive
# falhava e derrubava o canal; vídeo a vídeo é mais firme.
set -u

STREAM_KEY="${STREAM_KEY:-geki}"
VIDEO_DIR="${VIDEO_DIR:-/app/videos}"
VIDEO_URL="${VIDEO_URL:-}"
VIDEO_URLS="${VIDEO_URLS:-}"
# Marca d'água (logo transparente) no canto superior direito, igual canal de TV.
LOGO_FILE="${LOGO_FILE:-/app/logo-geki.png}"
RTMP_URL="rtmp://127.0.0.1:1935/live/${STREAM_KEY}"

# Transmite UM vídeo (URL remota ou arquivo local) do início ao fim.
# -re = velocidade real (igual TV). Reencoda para 720p30 p/ padronizar.
play_one() {
  local src="$1"
  echo "[geki-loop] Tocando: $src"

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

  # -map "0:a:0?" = só a primeira faixa de áudio, se houver. Vídeo com
  # dois áudios (ex.: dublado + original) não quebra a transmissão.
  # Keyframe a cada 2s (30fps => GOP de 60): o Nginx só corta fragmento
  # HLS em keyframe, então sem isso o fragmento estica (já vimos 50s) e
  # o player trava. -g/-keyint_min/-sc_threshold fixam o GOP em frames e
  # -force_key_frames garante o corte por TEMPO mesmo se os timestamps
  # da fonte vierem irregulares. -r 30 + fps_mode cfr mantêm saída CFR.
  ffmpeg -hide_banner -loglevel warning \
    -re -i "$src" \
    "${LOGO_ARGS[@]}" \
    -filter_complex "$FILTER" \
    -map "[v]" -map "0:a:0?" \
    -c:v libx264 -preset veryfast -b:v 2500k -maxrate 2500k -bufsize 5000k \
    -r 30 -fps_mode cfr \
    -g 60 -keyint_min 60 -sc_threshold 0 \
    -force_key_frames "expr:gte(t,n_forced*2)" \
    -c:a aac -b:a 128k -ar 44100 -ac 2 \
    -f flv "$RTMP_URL"
}

while true; do
  # Monta a grade desta volta: lista de vídeos na ordem de exibição.
  PLAYLIST=()

  if [ -n "$VIDEO_URLS" ]; then
    # VIDEO_URLS: URLs separadas por vírgula ou quebra de linha, na ordem da grade.
    while IFS= read -r u; do
      u="$(printf '%s' "$u" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      [ -n "$u" ] && PLAYLIST+=("$u")
    done <<EOF
$(printf '%s\n' "$VIDEO_URLS" | tr ',' '\n')
EOF
  elif [ -n "$VIDEO_URL" ]; then
    PLAYLIST+=("$VIDEO_URL")
  else
    # Arquivos locais em ordem alfabética = ordem da programação.
    # Nomeie 01-..., 02-... para controlar.
    while IFS= read -r f; do
      [ -n "$f" ] && PLAYLIST+=("$f")
    done <<EOF
$(find "$VIDEO_DIR" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.webm' \) | sort)
EOF
  fi

  if [ "${#PLAYLIST[@]}" -eq 0 ]; then
    echo "[geki-loop] Nenhum vídeo na grade — aguardando 30s..."
    sleep 30
    continue
  fi

  echo "[geki-loop] Grade (${#PLAYLIST[@]} vídeo(s)), transmitindo para $RTMP_URL"
  printf '[geki-loop]   %s\n' "${PLAYLIST[@]}"

  # Um ffmpeg por vídeo, um depois do outro. Se um falhar (link fora do
  # ar, arquivo ruim), pula para o próximo em vez de derrubar o canal.
  for src in "${PLAYLIST[@]}"; do
    if ! play_one "$src"; then
      echo "[geki-loop] Falhou: $src — pulando para o próximo em 5s..."
      sleep 5
    fi
  done

  echo "[geki-loop] Fim da grade, repetindo..."
done
