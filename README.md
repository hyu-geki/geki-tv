# GEKI ゲキ — TV de Animação 24h

Canal de TV online que toca vídeos originais em loop, 24 horas, igual TV de verdade.
Feito com **Nginx + módulo RTMP** (recebe o stream e gera HLS), **ffmpeg**
(toca a programação em sequência) e hospedado no **Railway** a partir do **GitHub**.

```
videos/*.mp4 ──ffmpeg (loop 24h)──▶ RTMP localhost:1935/live/geki
                                          │
                                   Nginx + RTMP
                                          │ gera HLS
                    ┌─────────────────────┼─────────────────────┐
                 Página player      /hls/geki.m3u8        /playlist.m3u
                 (navegador)        (TV / app IPTV)       (app IPTV)
                                                              │
                                          /epg.xml (guia de programação)
```

## O link do canal (pra TV e app de IPTV)

Depois do deploy, o link é sempre este formato:

```
https://SEU-DOMINIO.up.railway.app/hls/geki.m3u8
```

- **App de IPTV** (Smart TV, Android TV, celular): adicione como lista/playlist
  `https://SEU-DOMINIO.up.railway.app/playlist.m3u`
  ou cadastre o canal direto com o link `.m3u8` acima.
- **Navegador**: abra `https://SEU-DOMINIO.up.railway.app/` — a página já mostra
  o player e o link pronto pra copiar.
- **Guia de programação (EPG)**: `https://SEU-DOMINIO.up.railway.app/epg.xml`
  — a playlist acima já aponta para ele, então na maioria dos apps de IPTV o
  guia aparece sozinho (veja a seção do EPG abaixo).

## Passo a passo: GitHub + Railway

### 1. Coloque os vídeos da programação
Copie os vídeos originais para a pasta `videos/` (veja `videos/LEIA-ME.md`).
A ordem de exibição é a ordem alfabética dos nomes.

> ⚠️ Vídeo grande não cabe no GitHub (limite de 100 MB/arquivo) e o `.gitignore`
> já ignora `videos/*.mp4`. Opções: vídeos curtos/leves, **Git LFS**, ou subir
> os vídeos num **volume do Railway** e apontar `VIDEO_DIR` para ele.

**Alternativa sem guardar arquivo no servidor — `VIDEO_URLS` / `VIDEO_URL`:**
se você já tem os vídeos hospedados com **links diretos MP4** (por exemplo,
arquivos públicos do Google Drive), defina a variável `VIDEO_URLS` no Railway
(Settings → Variables) com os links **separados por vírgula ou quebra de
linha**, na ordem da grade. A GEKI toca um depois do outro e repete a grade
inteira em loop 24h, lendo direto das URLs — não ocupa espaço no Railway
nem no GitHub. Para um vídeo só, `VIDEO_URL` continua funcionando.
Se nenhuma das duas estiver definida, ela volta a tocar os arquivos locais
de `videos/` em sequência, como antes.

### 2. Suba o código no GitHub
```bash
cd geki-tv
git init
git add .
git commit -m "GEKI TV: Nginx RTMP + loop 24h"
git branch -M main
git remote add origin https://github.com/SEU-USUARIO/geki-tv.git
git push -u origin main
```

### 3. Crie o serviço no Railway
1. Em [railway.app](https://railway.app) → **New Project → Deploy from GitHub repo**
   e escolha o repositório `geki-tv`. O Railway detecta o `Dockerfile` sozinho.
2. Em **Settings → Networking → Public Networking**, clique em
   **Generate Domain**. Esse é o seu `SEU-DOMINIO.up.railway.app`.
3. Em **Settings → Variables**, adicione:
   - `PUBLIC_URL` = `https://SEU-DOMINIO.up.railway.app` (gera a playlist IPTV pronta)
   - `STREAM_KEY` = `geki` (opcional; é o nome do canal no link `.m3u8`)
   - `LOOP_ENABLED` = `1` (opcional; `0` desliga o loop p/ transmitir via OBS)
   - `VIDEO_URLS` = links diretos MP4 separados por vírgula ou quebra de
     linha (opcional; tocam em sequência em loop em vez dos arquivos de
     `videos/`). `VIDEO_URL` = um único link, também aceito.
4. Aguarde o deploy ficar verde e abra o domínio: o player deve começar a tocar
   em alguns segundos (o HLS leva ~10–20s para gerar os primeiros pedaços).

### 4. (Opcional) Transmitir ao vivo de fora, tipo OBS
O RTMP aceita publicação só de dentro do container (segurança). Para liberar
o OBS, no Railway ative **TCP Proxy** para a porta `1935`
(Settings → Networking) e ajuste `allow publish` no `nginx.conf.template`.
Aí o OBS aponta para `rtmp://endereco-do-proxy:PORTA/live` com a chave `geki`,
e desligue o loop (`LOOP_ENABLED=0`) para não brigar pelo mesmo canal.

## EPG — guia de programação com os nomes que você escolher

A GEKI tem um **EPG** (o guia que mostra "o que está passando agora e o que
vem depois" no app de IPTV), em formato **XMLTV**, servido em:

```
https://SEU-DOMINIO.up.railway.app/epg.xml
```

É um guia "fake" no bom sentido: os nomes são os que você inventar, a grade
se repete todo dia e o app de IPTV lê normalmente, igual canal de verdade.

### Como trocar os nomes dos programas
Edite o arquivo **`epg/grade.json`** — é só trocar os textos:

```json
{
  "inicio": "08:00",
  "fim": "10:00",
  "titulo": "Miki",
  "descricao": "A Miki, personagem original de cabelo rosa, nas manhãs da GEKI.",
  "categoria": "Animação"
}
```

- `titulo` = nome que aparece no guia (troque pelos nomes que você escolher)
- `inicio` / `fim` = horários em formato 24h (`"08:00"`, `"20:30"`, `"24:00"`)
- `descricao` e `categoria` = texto e gênero que aparecem no app
- Pode adicionar/remover programas, desde que a grade cubra o dia sem buracos
- A grade de exemplo já vem com Miki, Entre Olhares e Segredos, GEKI Kids etc.

Depois de editar, faça commit/push e um novo deploy (ou restart) no Railway:
o `epg.xml` é gerado de novo na inicialização e depois 1x por dia, sempre
com 7 dias de guia pela frente. Para testar no computador:
`python3 scripts/generate_epg.py --config epg/grade.json --output public/epg.xml`

### Como colocar no app de IPTV
1. **Jeito fácil**: adicione só a playlist
   `https://SEU-DOMINIO.up.railway.app/playlist.m3u` no app. Ela já traz o
   link do EPG dentro dela (`url-tvg` / `x-tvg-url`) e o canal com
   `tvg-id="geki"`, que casa com o canal do `epg.xml` — o guia carrega junto.
2. **Se o app pedir o EPG separado**: no campo "EPG URL" / "XMLTV URL" do app,
   cole `https://SEU-DOMINIO.up.railway.app/epg.xml`.
3. Se o guia não aparecer de primeira, force a atualização do EPG nas
   configurações do app (geralmente "Atualizar EPG" / "Refresh EPG").

## Portas e variáveis

| Nome | Padrão | O que é |
|---|---|---|
| `PORT` | definida pelo Railway | Porta HTTP: player, `/hls/*.m3u8`, `/playlist.m3u` |
| `1935` | fixa | Porta RTMP de entrada (interna; externa só com TCP Proxy) |
| `STREAM_KEY` | `geki` | Nome do canal → `/hls/<STREAM_KEY>.m3u8` |
| `LOOP_ENABLED` | `1` | `1` toca `videos/` em loop; `0` espera transmissão externa |
| `PUBLIC_URL` | — | Domínio público; gera a `playlist.m3u` (com link do EPG) e o ícone do `epg.xml` com o link certo |
| `VIDEO_DIR` | `/app/videos` | Pasta dos vídeos (útil com volume do Railway) |
| `VIDEO_URLS` | — | Links diretos MP4 separados por vírgula ou quebra de linha; tocam em sequência em loop 24h em vez de `videos/` |
| `VIDEO_URL` | — | Um único link direto MP4 remoto; alternativa ao `VIDEO_URLS` |

## Testar localmente (com Docker)
```bash
docker build -t geki-tv .
docker run --rm -p 8080:8080 -p 1935:1935 geki-tv
# abra http://localhost:8080  |  link IPTV: http://localhost:8080/hls/geki.m3u8
```

## Custos e regras (importante)
- **Railway não é grátis pra sempre**: rodar 24h consome crédito/plano pago.
  Confira o preço antes de deixar no ar direto.
- **Só conteúdo original ou com licença.** Episódio de anime famoso sem licença
  derruba o canal e pode derrubar a conta. A GEKI nasceu pra passar as
  animações originais do hyu (Miki, Entre Olhares e Segredos etc.).

## Estrutura
```
geki-tv/
├── Dockerfile              # Nginx + RTMP + ffmpeg num container
├── nginx.conf.template     # RTMP (1935) + HLS + player HTTP
├── railway.toml            # config de deploy/healthcheck do Railway
├── playlist.m3u            # modelo de playlist pra app de IPTV (já aponta pro EPG)
├── epg/
│   └── grade.json          # ← edite aqui os nomes/horários do guia de programação
├── public/                 # página player + logo (+ epg.xml gerado)
├── scripts/
│   ├── entrypoint.sh       # sobe Nginx (+ gera playlist e epg.xml)
│   ├── generate_epg.py     # gera o epg.xml (XMLTV) a partir de epg/grade.json
│   └── loop.sh             # ffmpeg tocando videos/ em loop 24h
└── videos/                 # ← coloque aqui os vídeos da programação
```
