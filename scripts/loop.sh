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
RTMP_URL="${RTMP_URL:-rtmp://127.0.0.1:1935/live/${STREAM_KEY}}"
# Grade local curta (comerciais de ~10s): um ffmpeg por vídeo reconecta no
# RTMP a cada poucos segundos, os timestamps reiniciam e o Nginx gera
# fragmentos HLS de 50s que o player não toca. Para grade curta, juntamos
# tudo num único arquivo de vários minutos e transmitimos em loop infinito
# num ffmpeg só, sem reconectar e com timestamps contínuos.
COMBINED_FILE="${COMBINED_FILE:-/tmp/geki-comerciais.mp4}"
COMBINED_SIG_FILE="${COMBINED_SIG_FILE:-/tmp/geki-comerciais.sig}"
SHORT_THRESHOLD_SECS="${SHORT_THRESHOLD_SECS:-300}"   # grade < 5min = curta
COMBINED_TARGET_SECS="${COMBINED_TARGET_SECS:-600}"   # arquivo final ~10min

# Codificação única de TODOS os modos (remoto, local e comerciais), para
# máxima compatibilidade com app de IPTV / decodificador de hardware de TV
# (que mostra tela preta com stream que o navegador toca de boa):
# - H.264 Main@4.0 explícito: sem deixar o x264 escolher High sozinho;
# - sem B-frames (-bf 0): sem reordenação de frames, que alguns
#   decodificadores baratos e o HLS do nginx-rtmp tratam mal;
# - yuv420p 8-bit, 720p30 CFR, SAR 1:1 (setsar nos filtros);
# - cor BT.709 limitada explícita (VUI do x264 + tags): fonte SD vinha
#   com matriz smpte170m em 720p, combinação que TV pode recusar;
# - keyframe a cada 2s: o Nginx só corta fragmento HLS em keyframe,
#   então sem isso o fragmento estica (já vimos 50s) e o player trava.
#   -g/-keyint_min/-sc_threshold fixam o GOP em frames e
#   -force_key_frames garante o corte por TEMPO mesmo se os timestamps
#   da fonte vierem irregulares.
VIDEO_ENC_ARGS=(
  -c:v libx264 -profile:v main -level:v 4.0 -pix_fmt yuv420p
  -preset veryfast -bf 0
  -x264-params "colorprim=bt709:transfer=bt709:colormatrix=bt709"
  -b:v 2500k -maxrate 2500k -bufsize 5000k
  -color_range tv -color_primaries bt709 -color_trc bt709 -colorspace bt709
  -r 30 -fps_mode cfr
  -g 60 -keyint_min 60 -sc_threshold 0
  -force_key_frames "expr:gte(t,n_forced*2)"
)
# AAC-LC explícito (não deixar o padrão implícito), 128k, 44.1kHz, estéreo.
AUDIO_ENC_ARGS=(-c:a aac -profile:a aac_low -b:a 128k -ar 44100 -ac 2)
# Áudio com timestamps zerados e contínuos: async corrige deriva/furos da
# fonte e first_pts=0 alinha o início com o vídeo (setpts=N/(30*TB)).
AUDIO_FILTER="aresample=44100:async=1:first_pts=0,asetpts=N/SR/TB"
# Base de vídeo normalizada: desentrelaça só se a fonte for entrelaçada,
# escala/pad para 1280x720 com dimensões pares, SAR 1:1, 30fps e
# timestamps contínuos a partir de zero pelo número do frame — fonte do
# Drive pode vir com start_time deslocado ou timestamps irregulares, e
# isso vira tela preta em player que espera sincronia desde o início.
VIDEO_BASE_FILTER="yadif=deint=interlaced,scale=1280:720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,setpts=N/(30*TB)"

# Transmite UM vídeo (URL remota ou arquivo local) do início ao fim.
# -re = velocidade real (igual TV). Reencoda para 720p30 p/ padronizar.
play_one() {
  local src="$1"
  echo "[geki-loop] Tocando: $src"

  # Marca d'água: logo transparente de 140px no canto superior direito,
  # com leve transparência (85% de opacidade), igual canal de TV.
  if [ -f "$LOGO_FILE" ]; then
    LOGO_ARGS=(-loop 1 -framerate 30 -i "$LOGO_FILE")
    FILTER="[0:v]${VIDEO_BASE_FILTER}[base];[1:v]scale=140:-1,format=rgba,colorchannelmixer=aa=0.85[logo];[base][logo]overlay=W-w-24:24:eof_action=endall,setpts=N/(30*TB),format=yuv420p[v]"
  else
    echo "[geki-loop] Logo não encontrada em $LOGO_FILE — transmitindo sem marca d'água"
    LOGO_ARGS=()
    FILTER="[0:v]${VIDEO_BASE_FILTER},format=yuv420p[v]"
  fi

  # -map "0:a:0?" = só a primeira faixa de áudio, se houver. Vídeo com
  # dois áudios (ex.: dublado + original) não quebra a transmissão.
  # +genpts gera PTS onde a fonte remota não traz; avoid_negative_ts
  # garante que o FLV/RTMP comece em zero, sem timestamp negativo.
  ffmpeg -hide_banner -loglevel warning \
    -fflags +genpts -re -i "$src" \
    "${LOGO_ARGS[@]}" \
    -filter_complex "$FILTER" \
    -map "[v]" -map "0:a:0?" \
    -filter:a "$AUDIO_FILTER" \
    "${VIDEO_ENC_ARGS[@]}" \
    "${AUDIO_ENC_ARGS[@]}" \
    -avoid_negative_ts make_zero -max_muxing_queue_size 1024 \
    -f flv "$RTMP_URL"
}

# Duração em segundos (inteiro) via ffprobe; 0 se não der para ler.
probe_duration() {
  local d
  d="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$1" 2>/dev/null)"
  printf '%s' "${d%%.*}" | grep -E '^[0-9]+$' || printf '0'
}

has_audio() {
  [ -n "$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$1" 2>/dev/null)" ]
}

# Junta os vídeos locais curtos num único arquivo de vários minutos:
# 1) concatena um ciclo normalizado (720p30, timestamps zerados, áudio
#    44.1kHz, marca d'água embutida, keyframe a cada 2s);
# 2) repete o ciclo com o demuxer concat (-c copy) até ~10 minutos.
build_combined() {
  local files=("$@") n="${#files[@]}" i dur total=0
  local durations=() inputs=() filter="" concat_in=""
  for ((i = 0; i < n; i++)); do
    dur="$(probe_duration "${files[$i]}")"
    [ "$dur" -gt 0 ] || { echo "[geki-loop] Sem duração legível: ${files[$i]}"; return 1; }
    durations+=("$dur")
    total=$((total + dur))
    inputs+=(-i "${files[$i]}")
    filter+="[$i:v]yadif=deint=interlaced,scale=1280:720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,trim=duration=$dur,setpts=N/(30*TB)[v$i];"
    if has_audio "${files[$i]}"; then
      filter+="[$i:a:0]aresample=44100,apad,atrim=0:$dur,asetpts=PTS-STARTPTS[a$i];"
    else
      filter+="anullsrc=channel_layout=stereo:sample_rate=44100,atrim=0:$dur,asetpts=PTS-STARTPTS[a$i];"
    fi
    concat_in+="[v$i][a$i]"
  done
  filter+="${concat_in}concat=n=$n:v=1:a=1[vcat][acat]"
  if [ -f "$LOGO_FILE" ]; then
    inputs+=(-loop 1 -framerate 30 -i "$LOGO_FILE")
    filter+=";[$n:v]scale=140:-1,format=rgba,colorchannelmixer=aa=0.85[logo];[vcat][logo]overlay=W-w-24:24:eof_action=endall,setpts=N/(30*TB),format=yuv420p[vout]"
  else
    filter+=";[vcat]setpts=N/(30*TB),format=yuv420p[vout]"
  fi

  local cycle="/tmp/geki-ciclo.mp4"
  echo "[geki-loop] Juntando $n vídeo(s) curto(s) (${total}s) num arquivo só..."
  ffmpeg -hide_banner -loglevel warning -y \
    "${inputs[@]}" \
    -filter_complex "$filter" \
    -map "[vout]" -map "[acat]" \
    "${VIDEO_ENC_ARGS[@]}" \
    "${AUDIO_ENC_ARGS[@]}" \
    -avoid_negative_ts make_zero -max_muxing_queue_size 1024 \
    -movflags +faststart "$cycle.tmp.mp4" || return 1
  mv "$cycle.tmp.mp4" "$cycle"

  # Repete o ciclo até passar do alvo (ex.: 50s x 12 = 10min).
  local repeats=$(( (COMBINED_TARGET_SECS + total - 1) / total ))
  [ "$repeats" -lt 1 ] && repeats=1
  [ "$repeats" -gt 120 ] && repeats=120
  local list="/tmp/geki-ciclo.txt" r
  : > "$list"
  for ((r = 0; r < repeats; r++)); do
    printf "file '%s'\n" "$cycle" >> "$list"
  done
  ffmpeg -hide_banner -loglevel warning -y \
    -f concat -safe 0 -i "$list" -c copy "$COMBINED_FILE.tmp.mp4" || return 1
  mv "$COMBINED_FILE.tmp.mp4" "$COMBINED_FILE"
  echo "[geki-loop] Arquivo combinado pronto: $COMBINED_FILE (${repeats}x ciclo de ${total}s)"
}

# Transmite o arquivo combinado em loop infinito, num ffmpeg só:
# sem reconectar no RTMP e com timestamps contínuos entre as voltas.
# A marca d'água já está embutida no arquivo.
play_combined() {
  echo "[geki-loop] Tocando comerciais em loop: $COMBINED_FILE"
  # setpts=N/(30*TB) mantém os timestamps contínuos entre as voltas do
  # -stream_loop (o N não reinicia), sem reconectar no RTMP.
  ffmpeg -hide_banner -loglevel warning \
    -fflags +genpts -stream_loop -1 -re -i "$COMBINED_FILE" \
    -map "0:v:0" -map "0:a:0?" \
    -filter:v "setsar=1,setpts=N/(30*TB),format=yuv420p" \
    -filter:a "$AUDIO_FILTER" \
    "${VIDEO_ENC_ARGS[@]}" \
    "${AUDIO_ENC_ARGS[@]}" \
    -avoid_negative_ts make_zero -max_muxing_queue_size 1024 \
    -f flv "$RTMP_URL"
}

while true; do
  # Monta a grade desta volta: lista de vídeos na ordem de exibição.
  PLAYLIST=()
  LOCAL=0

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
    LOCAL=1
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

  # Grade local curta (comerciais): junta tudo num arquivo de vários
  # minutos e toca em loop infinito. Se a junção falhar, cai para o
  # modo vídeo a vídeo abaixo em vez de derrubar o canal.
  if [ "$LOCAL" -eq 1 ]; then
    total=0
    for src in "${PLAYLIST[@]}"; do
      total=$((total + $(probe_duration "$src")))
    done
    if [ "$total" -gt 0 ] && [ "$total" -lt "$SHORT_THRESHOLD_SECS" ]; then
      sig="$(for src in "${PLAYLIST[@]}"; do stat -c '%n %s %Y' "$src" 2>/dev/null || ls -l "$src"; done)"
      if [ ! -f "$COMBINED_FILE" ] || [ "$(cat "$COMBINED_SIG_FILE" 2>/dev/null)" != "$sig" ]; then
        if build_combined "${PLAYLIST[@]}"; then
          printf '%s' "$sig" > "$COMBINED_SIG_FILE"
        else
          echo "[geki-loop] Falha ao juntar comerciais — tocando vídeo a vídeo"
          rm -f "$COMBINED_FILE" "$COMBINED_SIG_FILE"
        fi
      fi
      if [ -f "$COMBINED_FILE" ]; then
        play_combined || echo "[geki-loop] Transmissão dos comerciais caiu — reiniciando em 5s..."
        sleep 5
        continue
      fi
    fi
  fi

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
