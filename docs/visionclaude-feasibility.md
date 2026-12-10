# VisionClaude → Hermes + oMLX (local) Feasibility Study

*Read-only meleti. Repo shallow-clone sto `~/.hermes/cache/scratch/visionclaude-study`. Den egine alarm allilo i allagh kapoiou arxeiou tou user.*

---

## (a) Ti kanei o VisionClaude — Architecture

O VisionClaude exei **dyo mode** sto iOS app (`ClaudeBridge.swift`):

### Mode 1: "Channel" (default, to pio endiateriko)
```
Meta Ray-Ban glasses (MWDATCore/DAT SDK, 720p@30fps raw video)
   i iPhone camera (AVCaptureSession)
        |
        v
iOS App (SwiftUI)
  - RayBanManager / CameraManager: lambanei video frames, throttle ~1fps,
    JPEG quality 0.5-0.85 → Data (JPEG)
  - SpeechManager: SFSpeechRecognizer (on-device STT, en-US) me pause
    detection (~1.5s sigasia) → transcribed text
  - SessionViewModel: sto pause steilnei { text + teleftaio frame }
        |
        |  WebSocket ws://<mac>:18790/ws  (Bearer token sto header
        |  i ?token= query)
        |  payload: { id, text, source: "iphone"|"rayban", image: base64 }
        |  (mega eikones >100KB → POST /upload multipart/form-data)
        v
channel/server.ts (Bun, MCP server sto stdio + HTTP/WS server sto 0.0.0.0:18790)
  - WS/multipart minimes → apothikeusi JPEG sto ~/.claude/channels/visionclaude/inbox/
  - kanei MCP notification "notifications/claude/channel" me meta.file_path
    → to Claude Code (Opus) "blepei" ti toketa <channel source="visionclaude">
  - Claude Code apantara ME to MCP tool `reply` (ki `edit_message`)
  - server.ts broadcastarei sto WS: { type: "reply", id, text, audio_url? }
    (audio_url = ElevenLabs TTS flash_v2_5, optional)
        |
        v
iOS app: reply → AVAudioPlayer (audio_url) i fallback AVSpeechSynthesizer (on-device TTS)
```

**Claude-specific shedio einai MONO sto server.** To iOS app den kseri tipota gia
Claude Code — milai generic WebSocket/HTTP protocol me ena token. To MCP channel
contract (`notifications/claude/channel`, experimental `claude/channel` capability)
einai mesa sto server.ts, pou synadei me to Claude Code via stdio.

### Mode 2: "Gateway" (REST fallback, `server/`)
```
iOS app → POST /chat { text, images[base64], conversation_id } → Node/Express gateway
  gateway: @anthropic-ai/sdk (Claude Messages API, vision content blocks)
         + MCPManager (spawn MCP servers, tool_use → tool_result loop, max 10 iterations)
         + ConversationStore (in-memory history ana conversation_id)
  → { text, tool_calls[], conversation_id }
```
Afto einai Claude-API-specific (Anthropic SDK, tool_use blocks). To channel mode
einai pio "generic" kai einai to default.

### Extra endpoints sto channel server
- `GET /health`, `GET /local-ip`, `GET /token` (localhost mono), `GET /activity`
- `POST /send-sms` — iMessage/SMS mesa via AppleScript (osascript)
- `POST /config/tts` — runtime ElevenLabs key
- `GET /files/*` — serving TTS mp3 + attachments apo outbox/

---

## (b) Integration points gia Hermes + oMLX

Ta hevriska sto `~/.hermes/hermes-agent`:

1. **Platform plugin system** (`gateway/platforms/ADDING_A_PLATFORM.md`): ena
   `BasePlatformAdapter` plugin sto `~/.hermes/plugins/` exei **miden allagi sto
   core** — o gateway kanonizei adapter creation, config, auth, cron delivery,
   send_message routing. Einai to fosimo shimeio gia ena "visionclaude" platform.

2. **API server platform** (`gateway/platforms/api_server.py`): OpenAI-compatible
   `/v1/chat/completions`, `/v1/responses`, `/v1/runs` sto `localhost:8642`
   (API_SERVER_KEY). **Ypostirizei multimodal content** (`_normalize_multimodal_content`,
   image_url blocks) — ara images apo ti gialeia mpainoun se ena Hermes agent run
   meOLA ta toolsets/skills. To model einai provider-agnostic → oMLX
   `http://127.0.0.1:8000/v1` (DaisyRose-27B ktl.) bainei configure os provider.

3. **Webhook platform** (`gateway/platforms/webhook*.py`): POST → agent run me
   prompt template, filters, scripts, media ingress (`native_text_v1.media`).
   Xrjhsto gia "fire" events alla **den exei real-time return path** sto WS tis
   telefonou — den einai kai kali epilogi gia interactive voice loop.

4. **Voice/TTS**: o iOS app exei idi on-device STT (SFSpeechRecognizer) kai
   fallback TTS (AVSpeechSynthesizer) — **den xreiazetai allilo**. To Hermes
   speech/ module (transcription, synthesis, wake_word) einai extra option.

### Protases enarmonis (kata proterotita)

**Option A — "Hermes Channel Bridge" (synistomeni, MVP):**
Krata to iOS app os-echo. Grafo ena mikro server (Python aiohttp i krata to
Bun server.ts) pou:
- Akouei to idio protocol: WS `/ws` + `POST /upload` + Bearer token
- Stin lambansi minymatos {text, image} → kanei POST sto Hermes api_server
  (`http://localhost:8642/v1/chat/completions`, multimodal content me image_url,
  session per conversation) — **to Hermes trehei mesa ola ta toolsets/skills tou**
- To apantima → broadcast `{type:"reply", text}` sto WS (khwnis to audio_url
  i valou local TTS)
- O provider tis Hermes configurations → oMLX local models

Kostos: ~150-250 grammes Python. To iOS app **den allazei ola** (mono host/port/token
sto Settings — idi exei config UI).

**Option B — Gemini plugin platform (pi "orthi" alla pio baria):**
Grafo `~/.hermes/plugins/visionclaude/` me `plugin.yaml` + `adapter.py`
(BasePlatformAdapter) pou hostarei to WS server mesa sto gateway process.
Pleon: status display, cron delivery, auth — alla kai perissotera hooks na
katalaveis. Xrisimo macros gia production.

**Option C — ap'uta sto oMLX (chatisto, chane ta tools):**
To bridge server kanei direktos POST sto oMLX `/v1/chat/completions` me vision.
Poly aplo alla xaneisola ta Hermes tools/skills/memory — den sinistatai.

---

## (c) Ti allazei vs ti ginetai reuse

| Component | Status |
|---|---|
| iOS app (ola: RayBanManager, CameraManager, SpeechManager, ClaudeBridge, SessionViewModel, Views) | **Reuse as-is** — to protocol einai generic WS/HTTP. Mono config (host/port/token) sto Settings UI |
| Meta Ray-Ban DAT SDK integration (MWDATCore/MWDATCamera) | **Reuse as-is** — den exei sxesi me to backend |
| On-device STT + fallback TTS | **Reuse as-is** |
| WS/HTTP protocol (payload schema, endpoints, token auth) | **Reuse as-is** — to bridge server tha tin omilisei afou einai |
| `channel/server.ts` MCP channel part (stdio → Claude Code) | **Antikathestai** — einai Claude-Code-specific; antakalypsetai me Hermes api_server call i BasePlatformAdapter |
| `server/` gateway (Anthropic SDK + MCP tool loop) | **Den xreiazetai** — i Hermes kanei idi agent loop me tools; an thelete Mono to REST fallback mode tou iOS, ena mikro OpenAI-compatible proxy arkei |
| ElevenLabs TTS (cloud) | **Proairitiko** — local-first: AVSpeechSynthesizer fallback idi uparxei i sto app; i Hermes TTS option |
| `/send-sms` AppleScript endpoint | Reuse (an thelete) — einai generic |

---

## (d) Effort estimate

- **MVP (Option A):** 1-2imes — bridge server (~200 lines) + Hermes api_server
  enabled + oMLX provider configured + testing me to iOS app. To iOS app
  prepei na buildarei sto Xcode mia fora (DAT SDK registration) — den einai
  kwdikas allagi, alla Xcode project + signed device.
- **Production (Option B plugin):** 3-5imes — adapter, config schema, auth,
  edge cases (reconnect, mega frames, concurrent sessions).
- **Testing/iteration:** +1-2imes gia latency tuning (local 27B vision ston
  M5 Max prepei na einai apodekto, alla camera frame size/quality kai STT
  pause threshold tha theloun tuning).

**Synola: ~1-2 imeres MVP, ~1 evdomada gia polish.**

---

## (e) Risks / Blockers

1. **Local vision model quality/latency:** to pipeline exei sxediasi gia
   Claude Opus-class vision. Ta oMLX models (DaisyRose-27B, Inkling-2-Mini)
   prepei na upostirizoun image input kai na einai apodekta se akribeia
   perigraphis. **Pithanos megalyno risk** — na dothei prosoxi sto
   poio model einai vision-capable kai se poia tauxytipota apakrinetai.
   (To Qwen flash-next den einai poly pithano vision.)
2. **DAT SDK / Meta Developer Mode:** i Ray-Ban streaming exigei Meta AI
   registration + Developer Mode sto telefon — den einai blocker tis enarmosis
   alla proipothesi pou prepei na exei idia xoris.
3. **Bun dependency:** to existing server.ts trehei me Bun; Option A Python
   aiohttp apofeyge to dependency. An menei Bun, prepei na installed (den
   egina kala sto read-only study).
4. **Security sto LAN:** o server akouei sto 0.0.0.0 me Bearer token — to idio
   pattern kai gia to Hermes bridge; na mnei sto LAN mono, token mandatory.
5. **Session continuity:** to iOS app perimene ena "reply" ana minuma; to
   Hermes api_server runs einai stateful ana session — xreiazetai mapping
   conversation_id ↔ Hermes session (sto MVP ena simple per-device session).
6. **STT mono en-US:** o SpeechManager exei `Locale(identifier: "en-US")`
   hardcoded — gia ellinika prepei mikro allagi sto iOS app (sto exei sxedi
   alla den einai anagkaio gia ti basal leitourgia).
7. **Claude Code channel contract den uparxei sto Hermes:** to
   `notifications/claude/channel` einai experimental Claude Code capability;
   i Hermes den to omilai. Di' auto to bridge prepei na kanei transpile tis
   minymes se OpenAI-format calls — micro allagi, alla den einai drop-in.

---

## Symperasma

**Feasible kai axio prospathias.** To iOS app einai ~90% reuse (to protocol
einai generic), i enarmosi stin Hermes einai mikro bridge server + konfigurasi tou
api_server platform me oMLX provider. To mono "dyo" einai (1) na epivaiwthei
oti kapoio local vision model sto oMLX apokrinetai gia real-time perigrafi,
kai (2) to iOS build/registration sto Xcode. Synistomeni prosengisi:
Option A MVP se 1-2 imeres, mesa apo ta uparxonta Hermes mechanisms
(api_server multimodal + platform plugins) — miden na allaxei sto core.
