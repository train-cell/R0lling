# Vision Bridge — Research & Plan (Handoff Document)

**Project:** Σύνδεση Meta Ray-Ban glasses / iPhone camera → Hermes Agent (Cyclops) → local models (oMLX)
**Ημερομηνία έναρξης:** 7 Δεκεμβρίου 2026
**Κατάσταση:** Research complete, MVP δεν έχει ξεκινήσει
**Στόχος:** "Real-life Jarvis" — φωνή + εικόνα από glasses σε τοπικά models, ME ΟΛΑ τα Hermes tools/skills, ΧΩΡΙΣ cloud

---

## 1. Context — Τι ζητάει ο χρήστης

Ο χρήστης έχει Meta Ray-Ban glasses και ήδη ένα bridge προς Cloud Code (υπάρχον GitHub project, εκτός*this machine — δεν βρέθηκε τοπικά*). Θέλει να αντικατασταθεί/συμπληρωθεί από ένα **local-first** setup:

- Glasses/iPhone camera + voice → **Hermes Agent** (το assistant του, "Cyclops")
- Hermes τρέχει με **oMLX local models** (`http://127.0.0.1:8000/v1`: DaisyRose-27B, Inkling-2-Mini, Qwen flash-next κ.λπ.)
- Όλα τα Hermes tools/skills/memory διαθέσιμα μέσα από το glasses loop
- Local-first hard rule: **κανένα cloud API** (ElevenLabs TTS = optional, Apple TTS fallback sufarktei)

---

## 2. Research που έγινε (7 Δεκεμβρίου 2026)

### 2.1 VisionClaude (github.com/mrdulasolutions/visionclaude)

**Τι είναι:** iOS app + local server που συνδέει iPhone/Meta Ray-Ban με Claude Code μέσω WebSocket. MIT, 76 stars, ενεργό (Dec 2026), v1.1.0.

**Το κρίσιμο εύρημα: Το iOS app ΔΕΝ είναι Claude-specific.**

#### Architecture (από read-only study)
```
Meta Ray-Ban (DAT SDK, 720p@30fps) ή iPhone camera (1080p@30fps)
    ↓ throttle ~1fps, JPEG q0.5-0.85
iOS App (SwiftUI)
  - RayBanManager / CameraManager: video frames
  - SpeechManager: SFSpeechRecognizer ON-DEVICE STT (en-US hardcoded), pause detection ~1.5s
  - SessionViewModel: στο pause στέλνει {text + τελευταίο frame}
    ↓ WebSocket ws://<mac>:18790/ws (Bearer token sto header/i ?token=)
    ↓ payload: {id, text, source: "iphone"|"rayban", image: base64}
    ↓ (μέγα εικόνες >100KB → POST /upload multipart)
channel/server.ts (Bun, MCP stdio → Claude Code)  ← MONO ΑΥΤΟ ειναι Claude-specific
    ↓ MCP notification "notifications/claude/channel"
Claude Code απαντά με MCP tool `reply` → broadcast {type:"reply", text, audio_url?}
    ↓
iOS app: AVAudioPlayer (audio_url) i fallback AVSpeechSynthesizer (on-device TTS)
```

**Extra endpoints:** `GET /health`, `/local-ip`, `/token`, `/activity`, `POST /send-sms` (AppleScript), `POST /config/tts`, `GET /files/*`

**Gateway mode (εναλλακτικό):** REST `POST /chat` με Anthropic SDK — Claude-API-specific, δεν χρειάζεται για εμάς.

#### Ti einai reuse vs αντικατάσταση
| Component | Status |
|---|---|
| iOS app (όλα: RayBanManager, CameraManager, SpeechManager, ClaudeBridge, SessionViewModel, Views) | **REUSE AS-IS** — generic WS protocol, mono config host/port/token sto Settings UI |
| Meta DAT SDK integration (MWDATCore/MWDATCamera) | **REUSE AS-IS** |
| On-device STT + fallback TTS | **REUSE AS-IS** |
| WS/HTTP protocol (payload schema, endpoints, token auth) | **REUSE AS-IS** — to bridge tha tin omilisei |
| `channel/server.ts` (MCP stdio → Claude Code) | **ΑΝΤΙΚΑΘΙΣΤΑΤΑΙ** — einai to mono Claude-specific shmeio |
| `server/` gateway (Anthropic SDK) | **ΔΕΝ ΧΡΕΙΑΖΕΤΑΙ** — i Hermes kanei idi agent loop |
| ElevenLabs TTS (cloud) | **OPTIONAL** — local-first: AVSpeechSynthesizer idi uparxei |

### 2.2 Hermes integration points (επαληθευμένα sto source)

1. **API server platform** (`~/.hermes/hermes-agent/gateway/platforms/api_server.py`):
   - OpenAI-compatible `/v1/chat/completions`, `/v1/responses`, `/v1/runs` sto **`localhost:8642`** (env `API_SERVER_KEY`, `DEFAULT_PORT = 8642`)
   - **Multimodal content υποστηρίζεται** (`_normalize_multimodal_content`, image_url blocks)
   - Provider-agnostic → oMLX models bainoun configure os provider
   - Secondary profiles sto `/p/<profile>/...` (gateway.multiplex_profiles)

2. **Platform plugin system** (`gateway/platforms/ADDING_A_PLATFORM.md`):
   - `BasePlatformAdapter` plugin sto `~/.hermes/plugins/` = **miden allagi sto core**
   - O gateway kanonizei: adapter creation, config, auth, cron delivery, send_message routing

3. **Webhook platform:** POST → agent run me prompt template — alla **OXI real-time return path** sto WS → den einai kai kali epilogi gia interactive voice loop

4. **Voice/TTS sto iOS app idi einai local:** SFSpeechRecognizer (on-device STT) + AVSpeechSynthesizer fallback — **den xreiazetai allilo**

### 2.3 Side quests που ολοκληρώθηκαν στην ίδια session (σχετικά αλλα οχι stone critical path)

- **Cohere Transcribe 2 migration:** Το STT pipeline του χρήστη (voice messages WhatsApp) anemiase sto whisper-large-v3-turbo → **ναι Cohere Transcribe 2** (MLX, `~/AI-Lab/models/audio/cohere-transcribe-2.0`, mlx-audio 0.6.10). Tool: `~/AI-Lab/bin/transcribe_audio.py`. **Σχετικό:** apoauto einai to template gia ti local STT se ayto to project (an i iOS app STT prepei na allaxei).
- **Agent-Reach 1.6.1 installed** (uv tool, skill sto `~/.hermes/skills/agent-reach`): github/youtube/web/bilibili/v2ex channels energy. Twitter/Reddit OHXI me login (ban risk) — DEN egkatastikan.
- **Sous Chef installed** (video editor plugin + editor sto `~/tools/sous-chef`, server sto 127.0.0.1:62825) — den sxetizei me auto to project, alla uparxei.

---

## 3. Το πλάνο — Integration options

### Option A — "Hermes Channel Bridge" (ΣΥΝΙΣΤΩΜΕΝΗ, MVP)

Krata to iOS app os-echo. Grafo ena **mikro bridge server (~150-250 grammes Python aiohttp)** pou:

1. Akouei to idio protocol: WS `/ws` + `POST /upload` + Bearer token sto port 18790 (i diko tou)
2. Stin lambansi minymatos `{id, text, source, image}` → kanei POST sto **Hermes api_server** (`http://localhost:8642/v1/chat/completions`, multimodal content me image_url, session ana conversation/device)
3. To Hermes apantao MEOLA ta tools/skills tou (trehei me oMLX provider)
4. To apantima → broadcast `{type:"reply", id, text}` sto WS (khwnis to audio_url i valou local TTS)

**Kostos:** ~200 lines Python. iOS app **den allazei ola** (mono host/port/token sta Settings).
**Effort:** MVP 1-2 μέρες, production polish ~1 evdomada.

### Option B — Hermes platform plugin (production)

`~/.hermes/plugins/vision-bridge/` me `plugin.yaml` + `adapter.py` (BasePlatformAdapter) pou hostarei to WS server mesa sto gateway process. Pleon: status display, cron delivery, auth, reconnect handling. **Effort:** 3-5 μέρες. Xrisimo macros gia production meta apo to MVP.

### Option C — Απ'ευθείας sto oMLX (ΔΕΝ συνιστάται)

Bridge server kanei direktos POST sto oMLX `/v1/chat/completions` me vision. Poly aplo alla **xaneisola ta Hermes tools/skills/memory** — den einai o stoxos tou user.

---

## 4. Risks / Blockers (με σειρά σοβαρότητας)

1. **🔴 Local vision model quality/latency — ΤΟ ΜΕΓΑ ΡΙΣΚΟ.**
   To pipeline exei sxediasi gia Claude Opus-class vision. Prepei na epivaiwthei:
   - Poia oMLX models deiχονται images (vision-capable)? DaisyRose-27B? Inkling-2-Mini?
   - Se poia tauxytipota apokrinetai i perigrafi eikonon?
   - (Qwen flash-next den einai poly pithano vision — na epivaiwthei)
   - **Action gateway MVP:** test me aplo prompt "perigrafe ti blepis" se real frames apo ta glasses
   - An den uparxei kalo local vision model: sketa (1) small VLM sto oMLX, (2) hybrid me cloud vision mono gia images (parakasi local-first gia ti voithia), (3) allili sis

2. **🟠 Meta DAT SDK registration + Developer Mode:** i Ray-Ban streaming exigei Meta AI app + Developer Mode sto iPhone + developers.meta.com registration (Team ID + Bundle ID). Den einai blocker tis enarmosis alla proipothesi. O user to exei idi kanei gia to tresh bridge (na epivaiwthei).

3. **🟠 iOS build sto Xcode:** to app prepei xthei mia fora (signed device, DAT SDK SPM package apo facebook/meta-wearables-dat-ios). Xcode 27.2 einai sto `~/Downloads/Xcode.app` (xcode-select deixnei se CLT — requires `sudo xcode-select -s`).

4. **🟡 STT hardcoded en-US:** o SpeechManager exei `Locale(identifier: "en-US")`. Gia ellinika mikri allagi sto iOS app (sto exei sxedi alla den anagkaio gia ti basal leitourgia — o user milao Greeklish/mixed).

5. **🟡 Security sto LAN:** o server akouei sto 0.0.0.0 me Bearer token — LAN mono, token mandatory (ido pattern me to VisionClaude).

6. **🟡 Session continuity:** mapping conversation_id ↔ Hermes session (sto MVP ena simple per-device session; api_server memory_sessions uparxoun gia poly).

7. **🟢 Bun dependency:** apofeygetai me Python aiohttp bridge (to original server.ts thelei Bun).

---

## 5. Next steps gia ton epomeno agent

### Phase 0 — Validation (πΡΙΝ γράψεις kappacode)
1. [ ] **Vision model test:** rixa oMLX models me images (curl sto :8000/v1/chat/completions me image_url content block) — poio dexetai, poio grigoro
2. [ ] **Hermes api_server test:** enable sto Hermes config, rixa `POST localhost:8642/v1/chat/completions` me multimodal content — epivaiwse to pipeline
3. [ ] **Epivaiosi oti o user exei DAT SDK registration energy** (gia ta glasses) i mono iPhone camera arketa MVP

### Phase 1 — MVP Bridge
4. [ ] Grafo `bridge/server.py` (~200 lines aiohttp): WS /ws + POST /upload + Bearer token → Hermes api_server multimodal call → reply broadcast
5. [ ] Test me WebSocket client simulator (proto to iOS app den xreiazetai Xcode yet)
6. [ ] Build iOS app sto Xcode, configure host/port/token sta Settings
7. [ ] End-to-end test: iPhone camera → bridge → Hermes (oMLX model) → voice reply

### Phase 2 — Polish
8. [ ] STT ellinika/greeklish (ios allagi i alternative STT)
9. [ ] Latency tuning (frame size/quality, STT pause threshold)
10. [ ] Option B: platform plugin gia production (status, cron, auth, reconnect)

---

## 6. Χρήσιμα paths & commands

| Ti | Pou |
|---|---|
| Feasibility study (analitiki) | `docs/visionclaude-feasibility.md` (autó to project) + vault: `AI-Lab/vault/projects/cyclops/10_episodic/2026-12-07_visionclaude-feasibility.md` |
| VisionClaude repo (study clone — scratch, 24h TTL) | `~/.hermes/cache/scratch/visionclaude-study` — **ANA clone:** `git clone --depth 1 https://github.com/mrdulasolutions/visionclaude` |
| Hermes api_server source | `~/.hermes/hermes-agent/gateway/platforms/api_server.py` (port 8642, API_SERVER_KEY) |
| Hermes platform guide | `~/.hermes/hermes-agent/gateway/platforms/ADDING_A_PLATFORM.md` |
| oMLX server | `http://127.0.0.1:8000/v1` (authenticated) |
| Cohere Transcribe 2 tool | `~/AI-Lab/bin/transcribe_audio.py` |
| Cohere v2 MLX weights | `~/AI-Lab/models/audio/cohere-transcribe-2.0` |
| Agent-Reach CLI | `agent-reach` (uv tool), skill: `~/.hermes/skills/agent-reach` |
| Xcode | `~/Downloads/Xcode.app` (xcode-select fix: `sudo xcode-select -s ~/Downloads/Xcode.app/Contents/Developer`) |
| Hermes Python | `~/.hermes/tools/python-3.14.9+20261021-darwin-arm64/bin/python3` |

---

## 7. Decisions already made (μην τα αμφισβητήσεις χωρίς λόγο)

- ✅ **Option A (Python bridge) > Option B (plugin)** gia MVP — less risk, faster iteration. Option B meta.
- ✅ **iOS app reuse as-is** — to protocol einai generic, den axizei na xanagraphei
- ✅ **Hermes api_server > direct oMLX** — ta tools/skills/memory einai o stoxos
- ✅ **Local-first:** Kanena cloud API sto critical path (ElevenLabs TTS optional, Apple TTS fallback)
- ✅ **Agent-Reach twitter/reddit channels DEN egkatastikan** (ban risk) — min ta ksechneis
- ✅ Project einai **local-only git repo**, Xwris remote (kanonas tou user: rejects pushes, never publish)

---

*Document generated 2026-12-07 meta apo read-only meleti + session me ton user. Olo to pliroforiko einai base ston kwdika pou exei diavastei, oxi stis hyposeis.*