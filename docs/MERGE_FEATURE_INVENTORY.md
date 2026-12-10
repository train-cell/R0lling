# MERGE FEATURE INVENTORY — ROLLING-VISION-MERGE

Πλήρης απογραφή **κάθε** feature και των δύο repos — R0lling (`~/antigarvity/R0lling`, branch `merge/vision-bridge`) και Vision Bridge (`~/vision-bridge`, **read-only** κατά R10) — με το permanent parity mechanism `scripts/parity_sweep.py`.

> **Στόχος:** «κανένα feature δεν χάνεται» — κάθε γραμμή έχει coverage, owner module (matrix §7 του master plan) και φάση/task (§8). Το document συντηρείται από τον **orchestrator** (βλ. `docs/MERGE_PARITY_PROTOCOL.md`).

## Baseline κατάσταση (P0-T2, 2026-12-08)

- **R0lling features: 82 γραμμές — όλες `VERIFIED`** (baseline P0-T1: 380/380 tests green, 5/5 guards exit 0, iOS Simulator build green — βλ. `docs/merge-evidence/P0-T1/`).
- **Vision Bridge features: 21 γραμμές — μετά το P2: 12 `PORTED` + 9 `MISSING`** (το capture layer μεταφέρθηκε στο P2-T1/T3· τα υπόλοιπα ανήκουν σε P3–P9 — βλ. `docs/merge-evidence/parity/P2/sweep-output.md`: gaps 58→33).
- Status values: `MISSING` (λείπει από το merged repo) / `PORTED` (μετεγγράφηκε, χωρίς πλήρη επαλήθευση) / `VERIFIED` (μετεγγράφηκε + tests/guards πράσινα).
- Ο αριθμός gaps του `parity_sweep.py` στο baseline αντιστοιχεί στις 21 VB γραμμές (plus signal-level details: endpoints, permissions, bundle id).

## Πίνακας — R0lling features (πηγή: R0lling · owner μετά το merge)

| # | Feature | Πηγή | Αρχεία πηγής | Owner module | Φάση/task | Status | Evidence |
|---|---|---|---|---|---|---|---|
| 1 | AI routing & connectors (AIRouter, HermesConnector, DirectAPIConnector) | R0lling | `Sources/R0lling/AI/AIRouter.swift`, `AIConnectorProtocol.swift`, `AIHTTPClient.swift`, `HermesConnector.swift`, `DirectAPIConnector.swift` | R0lling/AI | P8-T1 (ενοποίηση routing) | VERIFIED | P0-T1: 380 tests |
| 2 | PII redaction & secrets (OutboundPIIRedactor, KeychainSecretStore) | R0lling | `Sources/R0lling/AI/OutboundPIIRedactor.swift`, `KeychainSecretStore.swift` | R0lling/AI | P8-T2 (context & PII) | VERIFIED | P0-T1 tests |
| 3 | On-device vision analysis | R0lling | `Sources/R0lling/AI/OnDeviceVisionService.swift`, `OnDeviceVisionAnalysisPipeline.swift` | R0lling/AI | P7-T3 (vision notes) | VERIFIED | P0-T1 tests + probe scripts |
| 4 | Meal nutrition vision logging | R0lling | `Sources/R0lling/AI/MealNutritionVisionLogger.swift` | R0lling/AI | P7-T3 | VERIFIED | P0-T1 tests |
| 5 | Knowledge graph & NER | R0lling | `Sources/R0lling/AI/AssociativeKnowledgeGraphEngine.swift`, `LocalEntityRecognizer.swift` | R0lling/AI | P8-T2 | VERIFIED | P0-T1 tests + probes |
| 6 | Daily podcast generation | R0lling | `Sources/R0lling/AI/DailyPodcastGenerator.swift` | R0lling/AI | P8 (unification) | VERIFIED | P0-T1 tests |
| 7 | Request builder & speech completion registry | R0lling | `Sources/R0lling/AI/OpenAIChatRequestBuilder.swift`, `SpeechCompletionRegistry.swift` | R0lling/AI | P8-T1 | VERIFIED | P0-T1 tests |
| 8 | Hermes endpoint security (Asfaleia) | R0lling | `Sources/R0lling/AI/HermesEndpointAsfaleia.swift` | R0lling/AI | P8-T1, P11 (red team) | VERIFIED | P0-T1 tests + probe |
| 9 | AI error taxonomy | R0lling | `Sources/R0lling/AI/AIErrorTaxonomy.swift` | R0lling/AI | P8-T4 (offline/failure) | VERIFIED | P0-T1 tests |
| 10 | App entry & state (R0llingApp, AppState) | R0lling | `Sources/R0lling/App/R0llingApp.swift`, `AppState.swift` | R0lling/UI/Capture (session state → RollingCaptureKit/Session) | P6-T1 | VERIFIED | P0-T1 build |
| 11 | Watch connectivity | R0lling | `Sources/R0lling/App/WatchConnectivityCoordinator.swift` | R0lling/App | — (παραμένει· χωρίς merge task) | VERIFIED | P0-T1 build |
| 12 | Rolling buffer service | R0lling | `Sources/R0lling/Buffer/RollingBufferService.swift`, `RollingBufferProtocol.swift` | R0lling/Buffer + CaptureKit frames | P7-T2 | VERIFIED | P0-T1 tests |
| 13 | H.264 Annex-B remuxer | R0lling | `Sources/R0lling/Buffer/H264AnnexBRemuxer.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 tests |
| 14 | Highlight reel (muxer/journal committer/media finalizer) | R0lling | `Sources/R0lling/Buffer/HighlightReelMuxer.swift`, `HighlightReelJournalCommitter.swift`, `HighlightReelMediaFinalizer.swift` | R0lling/Buffer + Persistence | P7-T2 | VERIFIED | P0-T1 tests |
| 15 | Playable clip exporter | R0lling | `Sources/R0lling/Buffer/PlayableClipExporter.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 tests |
| 16 | Remote mirror stream server | R0lling | `Sources/R0lling/Buffer/RemoteMirrorStreamServer.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 tests |
| 17 | Encrypted diary store | R0lling | `Sources/R0lling/Core/EncryptedDiaryStore.swift` | R0lling/Core (encrypted stores) | P7-T4 | VERIFIED | P0-T1 tests |
| 18 | Shamir key shard engine | R0lling | `Sources/R0lling/Core/ShamirKeyShardEngine.swift` | R0lling/Core | P7-T4 | VERIFIED | P0-T1 tests |
| 19 | Vault cryptography | R0lling | `Sources/R0lling/Core/VaultCryptography.swift` | R0lling/Core | P7-T4, P12-T5 (data-at-rest) | VERIFIED | P0-T1 tests |
| 20 | HealthKit service & presentation | R0lling | `Sources/R0lling/Core/HealthKitService.swift`, `HealthKitAccessPresentation.swift`, `HealthMetricDisplayScale.swift` | R0lling/Core (HealthKit/Fitness/Sleep) | — (παραμένει· re-verify P10) | VERIFIED | P0-T1 tests |
| 21 | Fitness activity snapshot | R0lling | `Sources/R0lling/Core/FitnessActivitySnapshot.swift` | R0lling/Core | — (re-verify P10) | VERIFIED | P0-T1 tests |
| 22 | Sleep episode aggregator | R0lling | `Sources/R0lling/Core/SleepEpisodeAggregator.swift` | R0lling/Core | — (re-verify P10) | VERIFIED | P0-T1 tests |
| 23 | Time capsule engine | R0lling | `Sources/R0lling/Core/TimeCapsuleEngine.swift` | R0lling/Core | — (re-verify P10) | VERIFIED | P0-T1 tests |
| 24 | Feature readiness registry | R0lling | `Sources/R0lling/Core/FeatureReadinessRegistry.swift` | R0lling/Core | — | VERIFIED | P0-T1 tests |
| 25 | SovereignOS services | R0lling | `Sources/R0lling/Core/SovereignOSServices.swift` | R0lling/Core | — | VERIFIED | P0-T1 tests |
| 26 | Earcon feedback service | R0lling | `Sources/R0lling/Core/EarconFeedbackService.swift` | R0lling/Core | P4 (audio consolidation) | VERIFIED | P0-T1 tests |
| 27 | Core support types (taxonomy, models, sanitizers, gates) | R0lling | `Sources/R0lling/Core/AppErrorTaxonomy.swift`, `BoundedRegularFileReader.swift`, `Extensions.swift`, `ImageMetadataSanitizer.swift`, `JournalSearchRequestGate.swift`, `JournalTimeZoneIdentifier.swift`, `Models.swift` | R0lling/Core | — | VERIFIED | P0-T1 build |
| 28 | Clip watermark exporter | R0lling | `Sources/R0lling/Experimental/ClipWatermarkExporter.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 tests + probe |
| 29 | Hyperlapse trip compressor | R0lling | `Sources/R0lling/Experimental/HyperlapseTripCompressor.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 tests |
| 30 | Local Whisper offline service | R0lling | `Sources/R0lling/Experimental/LocalWhisperOfflineService.swift` | RollingCaptureKit/Audio (STT) | P4-T2 | VERIFIED | P0-T1 tests |
| 31 | Metal frame buffer pool | R0lling | `Sources/R0lling/Experimental/MetalFrameBufferPool.swift` | RollingCaptureKit (frames) / R0lling/Buffer | P2-T1, P7-T2 | VERIFIED | P0-T1 tests |
| 32 | Obsidian file watcher | R0lling | `Sources/R0lling/Experimental/ObsidianFileWatcher.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests |
| 33 | Proximity alert manager | R0lling | `Sources/R0lling/Experimental/ProximityAlertManager.swift` | R0lling/Core | — | VERIFIED | P0-T1 build |
| 34 | Spatial audio processor | R0lling | `Sources/R0lling/Experimental/SpatialAudioProcessor.swift` | RollingCaptureKit/Audio | P4 | VERIFIED | P0-T1 tests |
| 35 | Turn-taking guard | R0lling | `Sources/R0lling/Experimental/TurnTakingGuard.swift` | RollingCaptureKit/Audio (interruptions) | P4-T3 | VERIFIED | P0-T1 tests |
| 36 | Buffer config | R0lling | `Sources/R0lling/Experimental/BufferConfig.swift` | R0lling/Buffer | P7-T2 | VERIFIED | P0-T1 build |
| 37 | Sovereign engines (personalized/extended/helper/demo) | R0lling | `Sources/R0lling/Experimental/PersonalizedSovereignEngines.swift`, `SovereignExtendedEngines.swift`, `SovereignOSHelperEngines.swift`, `SovereignOSDemoCards.swift` | R0lling/Core + UI | — | VERIFIED | P0-T1 build |
| 38 | Pseudo-lexical vector search engine | R0lling | `Sources/R0lling/Experimental/PseudoLexicalVectorSearchEngine.swift` | R0lling/AI | P8-T2 | VERIFIED | P0-T1 tests |
| 39 | Unused telemetry views | R0lling | `Sources/R0lling/Experimental/UnusedTelemetryViews.swift` | R0lling/UI | — (candidate for removal στο P13 audit) | VERIFIED | P0-T1 build |
| 40 | Observation game engine | R0lling | `Sources/R0lling/Game/ObservationGameEngine.swift` | R0lling/Game | — | VERIFIED | P0-T1 tests |
| 41 | Scavenger hunt streak manager | R0lling | `Sources/R0lling/Game/ScavengerHuntStreakManager.swift` | R0lling/Game | — | VERIFIED | P0-T1 tests |
| 42 | Meta glasses adapter & protocol | R0lling | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift`, `MetaGlassesProtocol.swift` | RollingCaptureKit/DAT | P1-T1/T2, P3-T1 (`LiveMetaGlassesAdapter`) | VERIFIED | P0-T1 tests + probes |
| 43 | Meta DAT stream bridge | R0lling | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift` | RollingCaptureKit/DAT | P1-T2 (DAT delta 1.0.1→1.1.0) | VERIFIED | P0-T1 tests + probe |
| 44 | Meta DAT H.264 encoder | R0lling | `Sources/R0lling/Glasses/MetaDATH264Encoder.swift` | RollingCaptureKit/DAT | P1-T2 | VERIFIED | P0-T1 tests |
| 45 | Glasses stream lifecycle | R0lling | `Sources/R0lling/Glasses/GlassesStreamLifecycle.swift` | RollingCaptureKit/DAT/CaptureLifecycle | P1-T3 (lifecycle probe), P2-T2 | VERIFIED | P0-T1 tests + probes |
| 46 | Head gesture detector | R0lling | `Sources/R0lling/Glasses/HeadGestureDetector.swift` | RollingCaptureKit/DAT | P3 (live glasses) | VERIFIED | P0-T1 tests |
| 47 | Obsidian vault bridge | R0lling | `Sources/R0lling/Obsidian/ObsidianVaultBridge.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests |
| 48 | Agent folder manager | R0lling | `Sources/R0lling/Obsidian/AgentFolderManager.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests |
| 49 | Obsidian canvas generator | R0lling | `Sources/R0lling/Obsidian/ObsidianCanvasGenerator.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests |
| 50 | Vault bookmark store | R0lling | `Sources/R0lling/Obsidian/VaultBookmarkStore.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests |
| 51 | Vault directory file access | R0lling | `Sources/R0lling/Obsidian/VaultDirectoryFileAccess.swift` | R0lling/Obsidian | P7-T4 | VERIFIED | P0-T1 tests + probe |
| 52 | Backup/restore engine | R0lling | `Sources/R0lling/Persistence/BackupRestoreEngine.swift` | R0lling/Persistence | P7-T4 (backup/corruption) | VERIFIED | P0-T1 tests |
| 53 | JSON file storage service | R0lling | `Sources/R0lling/Persistence/JSONFileStorageService.swift` | R0lling/Persistence | P7-T1 (capture→journal) | VERIFIED | P0-T1 tests |
| 54 | Media storage service & mutation gate | R0lling | `Sources/R0lling/Persistence/MediaStorageService.swift`, `MediaReferenceMutationGate.swift` | R0lling/Persistence | P7-T1 | VERIFIED | P0-T1 tests |
| 55 | Journal media importer | R0lling | `Sources/R0lling/Persistence/JournalMediaImporter.swift` | R0lling/Persistence | P7-T1 | VERIFIED | P0-T1 tests |
| 56 | R0lling file protection | R0lling | `Sources/R0lling/Persistence/R0llingFileProtection.swift` | R0lling/Persistence | P7-T4, P12-T5 | VERIFIED | P0-T1 tests |
| 57 | Backup bundle content type | R0lling | `Sources/R0lling/Persistence/BackupBundleContentType.swift` | R0lling/Persistence | P7-T4 | VERIFIED | P0-T1 tests |
| 58 | Storage protocols | R0lling | `Sources/R0lling/Persistence/StorageProtocols.swift` | R0lling/Persistence | P7-T1 | VERIFIED | P0-T1 tests |
| 59 | Speech transcription service | R0lling | `Sources/R0lling/Speech/SpeechTranscriptionService.swift` | RollingCaptureKit/Audio (STT server+Apple) | P4-T2 | VERIFIED | P0-T1 tests |
| 60 | Acoustic trigger service | R0lling | `Sources/R0lling/Speech/AcousticTriggerService.swift` | RollingCaptureKit/Audio | P4-T3 (interruptions) | VERIFIED | P0-T1 tests |
| 61 | Transcript keyword tagger | R0lling | `Sources/R0lling/Speech/TranscriptKeywordTagger.swift` | R0lling/Speech → RollingCaptureKit/Audio | P4-T2, P6 | VERIFIED | P0-T1 tests + guard `verify_transcript_keyword_tagging.py` |
| 62 | Voice command parser | R0lling | `Sources/R0lling/Speech/VoiceCommandParser.swift` | RollingCaptureKit/Audio | P4-T2 | VERIFIED | P0-T1 tests |
| 63 | Voice emotion analyzer | R0lling | `Sources/R0lling/Speech/VoiceEmotionAnalyzer.swift` | R0lling/AI + Audio | P4 | VERIFIED | P0-T1 tests |
| 64 | Today view & share composer | R0lling | `Sources/R0lling/UI/TodayView.swift`, `TodayShareComposerView.swift` | R0lling/UI | P6 (assistant UI integration) | VERIFIED | P0-T1 build + guards |
| 65 | Calendar/journal view & entry editor | R0lling | `Sources/R0lling/UI/CalendarView.swift`, `EntryEditorSheet.swift` | R0lling/UI + Persistence | P7-T1 | VERIFIED | P0-T1 build |
| 66 | Fitness view | R0lling | `Sources/R0lling/UI/FitnessView.swift` | R0lling/UI | — (re-verify P10) | VERIFIED | P0-T1 build |
| 67 | Sleep report view | R0lling | `Sources/R0lling/UI/SleepReportView.swift` | R0lling/UI | — (re-verify P10) | VERIFIED | P0-T1 build |
| 68 | Assistant view | R0lling | `Sources/R0lling/UI/AssistantView.swift` | R0lling/UI/Capture + RollingCaptureKit/Session | P6-T1 (assistant destination) | VERIFIED | P0-T1 build + guard `verify_assistant_chat_context.py` |
| 69 | Settings view | R0lling | `Sources/R0lling/UI/SettingsView.swift` | R0lling/UI/Capture + SettingsView | P6-T2 (settings consolidation) | VERIFIED | P0-T1 build |
| 70 | Biohacking hub view | R0lling | `Sources/R0lling/UI/BiohackingHubView.swift` | R0lling/UI | — | VERIFIED | P0-T1 build |
| 71 | Creative studio hub view | R0lling | `Sources/R0lling/UI/CreativeStudioHubView.swift` | R0lling/UI | — | VERIFIED | P0-T1 build |
| 72 | Strategic vault hub view | R0lling | `Sources/R0lling/UI/StrategicVaultHubView.swift` | R0lling/UI | — | VERIFIED | P0-T1 build |
| 73 | Executive utility views | R0lling | `Sources/R0lling/UI/ExecutiveUtilityViews.swift` | R0lling/UI | — | VERIFIED | P0-T1 build + guard `verify_ui_source_contracts.py` |
| 74 | SovereignOS components | R0lling | `Sources/R0lling/UI/SovereignOSComponents.swift` | R0lling/UI | — | VERIFIED | P0-T1 build |
| 75 | Decision journal card view | R0lling | `Sources/R0lling/UI/DecisionJournalCardView.swift` | R0lling/UI | — | VERIFIED | P0-T1 build |
| 76 | Theme & shared components | R0lling | `Sources/R0lling/UI/Theme.swift`, `Components.swift` | R0lling/UI | P6-T4 (accessibility & visual QA) | VERIFIED | guard `verify_theme_apple_meta_compliance.py` |
| 77 | Photos picker & backup export picker | R0lling | `Sources/R0lling/UI/PhotosMediaPicker.swift`, `BackupBundleExportPicker.swift` | R0lling/UI/Camera + Persistence | P3-T2 (camera source), P7-T4 | VERIFIED | P0-T1 build |
| 78 | App Info.plist (URL scheme `com.personal.r0lling`, MWDAT keys, bluetooth/external-accessory background modes, Health/Camera/Mic/Speech/Photos/LocalNetwork/FaceID usage strings) | R0lling | `Apps/R0llingApp/Info.plist` | R0lling/App config | P3-T3 (permissions), P5-T3 (pairing) | VERIFIED | parity sweep: plist signals |
| 79 | XcodeGen project (bundle id `com.personal.r0lling`) | R0lling | `Apps/R0llingApp/project.yml` | R0lling/App config | P5-T2 (uni configuration) | VERIFIED | parity sweep: bundle_id |
| 80 | Test suite (42 test files) | R0lling | `Tests/R0llingTests/**` | R0lling (όλα modules) | P2-T3 (CaptureKit test target), P10-T1 | VERIFIED | P0-T1: 380/380 tests |
| 81 | Verification guards & probes (5 guards + subsystem verifier) | R0lling | `verification/verify_all_subsystems.py`, `verify_theme_apple_meta_compliance.py`, `verify_assistant_chat_context.py`, `verify_transcript_keyword_tagging.py`, `verify_ui_source_contracts.py` (+ probes) | R0lling/verification | P9-T2 (local CI parity), P10-T1 | VERIFIED | P0-T1: 5/5 guards exit 0 |
| 82 | Swift package manifest & CI workflow | R0lling | `Package.swift`, `.github/workflows/swift-ci.yml` | R0lling (infra) | P9-T2 | VERIFIED | P0-T1 build |

## Πίνακας — Vision Bridge features (πηγή: Vision Bridge · τελική κατάσταση: 21 PORTED / 0 MISSING — feature parity COMPLETE at P12· βλ. Σύνολο κάτω από τον πίνακα)

| # | Feature | Πηγή | Αρχεία πηγής | Owner module (μετά το merge) | Φάση/task | Status | Evidence |
|---|---|---|---|---|---|---|---|
| 83 | Chat models (ChatModels) | Vision Bridge | `ios/ClaudeVision/Models/ChatModels.swift` | RollingCaptureKit/Session + R0lling/AI | P6-T1, P8-T1 | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 84 | Claude config (ClaudeConfig) | Vision Bridge | `ios/ClaudeVision/Models/ClaudeConfig.swift` | R0lling/AI + P5-T2 configuration | P5-T2, P8-T3 | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 85 | Mode manager & vision modes (ModeManager, VisionMode) | Vision Bridge | `ios/ClaudeVision/Models/ModeManager.swift`, `VisionMode.swift` | R0lling/AI (modes & prompts) | P8-T3 | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 86 | Audio session manager (AVAudioSession owner) | Vision Bridge | `ios/ClaudeVision/Services/AudioSessionManager.swift` | RollingCaptureKit/Audio | P4-T1 (ένας AVAudioSession owner) | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 87 | Camera manager | Vision Bridge | `ios/ClaudeVision/Services/CameraManager.swift` | RollingCaptureKit/Camera | P3-T2 (camera source switching) | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 88 | ClaudeBridge client (WS/REST προς bridge) | Vision Bridge | `ios/ClaudeVision/Services/ClaudeBridge.swift` | RollingCaptureKit/Transport | P5-T1 (VisionBridgeClient) | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 89 | Frame source | Vision Bridge | `ios/ClaudeVision/Services/FrameSource.swift` | RollingCaptureKit/Transport + DAT frames | P3, P5-T1 | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 90 | RayBanManager (Ray-Ban glasses connection/telemetry) | Vision Bridge | `ios/ClaudeVision/Services/RayBanManager.swift` | RollingCaptureKit/DAT | P1, P3-T1 (`LiveMetaGlassesAdapter`) | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 91 | Speech manager (STT/TTS client) | Vision Bridge | `ios/ClaudeVision/Services/SpeechManager.swift` | RollingCaptureKit/Audio | P4-T2 (STT/TTS end-to-end) | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 92 | Session view model | Vision Bridge | `ios/ClaudeVision/ViewModels/SessionViewModel.swift` | RollingCaptureKit/Session | P6-T1 | PORTED | P2-T1 move + P2-T3 tests (78 CaptureKit green) |
| 93 | ContentView + CameraPreviewView + RayBanVideoView | Vision Bridge | `ios/ClaudeVision/Views/ContentView.swift` | R0lling/UI/Capture | P6-T1, P3 | PORTED | P6-T1/T4: CaptureAssistantView preview surface covers camera/glasses preview functionally (semantic attribution per DEV-6 name limitation); a11y labels + contrast verified |
| 94 | SettingsView + AddCustomModeView + RayBanInstructionsView | Vision Bridge | `ios/ClaudeVision/Views/SettingsView.swift` | R0lling/UI/Capture + SettingsView | P6-T2, P8-T3, UD-2 | PORTED | P6-T2 settings consolidated (12/12); AddCustomModeView PORTED P8-T3 (+edit support); RayBanInstructionsView PORTED (UD-2, 2026-12-09) — row COMPLETE |
| 95 | TranscriptView + MessageBubble | Vision Bridge | `ios/ClaudeVision/Views/TranscriptView.swift` | R0lling/UI/Capture | P6-T1 | PORTED | P6-T1/T4: CaptureAssistantView transcript + bubbles cover TranscriptView/MessageBubble functionally; VO labels + contrast fixed |
| 96 | ClaudeVisionApp (DAT configure + `visionbridge://pair` handling) | Vision Bridge | `ios/ClaudeVision/ClaudeVisionApp.swift` | RollingCaptureKit/DAT/CaptureLifecycle + P5-T3 pairing | P1, P5-T3 | PORTED | P2-T2 CaptureLifecycle absorbed; P5-T3 `f8e6dae` schemes declared (visionbridge+fb-viewapp); Session gating handoff → P6-T1 |
| 97 | Bridge server — 14 routes (`/`, `/health`, `/local-ip`, `/token`, `/ws`, `/upload`, `/transcribe`, `/message`, `/activity`, `/models`, `/hermes/info`, `/config/audio`, `/config/model`, `/files/{filename}`) · classes BridgeConfig, AuthRateLimiter, AudioWorkerClient, VisionBridgeApp | Vision Bridge | `bridge/server.py` (1417 γραμμές) | bridge/ | P9-T1 (ένσωματωση Python bridge) | PORTED | P9-T1 `1259b2a`: copied + pytest 10/10 + black-box :18799 |
| 98 | Audio worker — Cohere Transcribe 2 STT + Chatterbox TTS (handle_transcribe/handle_tts/handle_unload/_to_wav16k) | Vision Bridge | `bridge/audio_worker.py` (307 γραμμές) | bridge/ | P9-T1, P4-T2 | PORTED | P9-T1 `1259b2a`: copied + pytest 10/10 + black-box :18799 |
| 99 | Bridge simulator (make_test_frame/run_sim) | Vision Bridge | `bridge/simulator.py` (94 γραμμές) | bridge/ | P9-T1 (black-box check) | PORTED | P9-T1 `1259b2a`: copied + pytest 10/10 + black-box :18799 |
| 100 | Bridge test suite (10 tests) | Vision Bridge | `bridge/test_bridge.py` (391 γραμμές) | bridge/ | P9-T1 (`pytest` 10/10) | PORTED | P9-T1 `1259b2a`: copied + pytest 10/10 + black-box :18799 |
| 101 | Bridge runtime assets (run.sh, pyproject.toml, status.html, enable-tailscale-serve.sh) | Vision Bridge | `bridge/run.sh`, `bridge/pyproject.toml`, `bridge/status.html`, `bridge/enable-tailscale-serve.sh` | bridge/ | P9-T1, P9-T3 | PORTED | P9-T1 `1259b2a`: copied + pytest 10/10 + black-box :18799 |
| 102 | iOS Info.plist — `visionbridge` URL scheme, MWDAT keys, camera/mic/speech/local-network/bluetooth strings, Bonjour `_http._tcp`, background audio/bluetooth/external-accessory/processing, LSApplicationQueriesSchemes `fb-viewapp` | Vision Bridge | `ios/ClaudeVision/Info.plist` | R0lling/App config (permissions consolidation) | P3-T3, P5-T3 | PORTED | P5-T3: visionbridge+fb-viewapp schemes; MWDAT keys/usage strings/Bonjour pre-existing in R0lling plist; bgmode audio+processing EXCLUDED by user decision (OPEN-BY-POLICY, MERGE_UI_DECISIONS §6 Decision 2) |
| 103 | iOS project.yml — bundle id `com.johnak.visionbridge`, DAT exactVersion 1.1.0 | Vision Bridge | `ios/project.yml` | R0lling/App config + P1-T1 (DAT 1.1.0) | P1-T1, P5-T2 | PORTED | P1-T1: DAT exact 1.1.0 unified (guard tests); bundle_id com.johnak.visionbridge = deliberate deviation (plan §3 keeps com.personal.r0lling) — written justification per R15 |

**Σύνολο: 103 γραμμές — 82 R0lling (VERIFIED) + 21 Vision Bridge (21 PORTED — feature parity COMPLETE at P12).**

## Σημειώσεις & περιορισμοί

- **Owner module** σύμφωνα με το §7 ownership matrix του master plan. Γραμμές «— (παραμένει)»: feature που υπάρχει μόνο στο R0lling, δεν μετεγγράφεται από πουθενά — το parity του διασφαλίζεται αυτόματα (είναι ήδη στο merged repo) και επανελέγχεται Functional στα P10 gates.
- **Γραμμή 11 (Watch connectivity)**: δεν υπάρχει dedicated merge task στο §8· παραμένει ως έχει. Αν χρειαστεί αλλαγή, ο orchestrator προσθέτει γραμμή/αιτιολόγηση.
- **`bridge/test_bridge.py` (γραμμή 100)**: τα `test_*.py` δεν παράγουν parity signals από το `parity_sweep.py` (εξ ορισμού — tests δεν είναι features). Η parity επαλήθευση για το bridge suite γίνεται στο P9-T1 με εκτέλεση `pytest` 10/10.
- **Bundle id divergence** (`com.personal.r0lling` vs `com.johnak.visionbridge`): το merged repo κρατά το `com.personal.r0lling`. Το gap του sweep στο baseline είναι **σκόπιμο** και τεκμηριώνεται εδώ (written justification κατά R15/G6) — δεν χρειάζεται νέο task.
- **DAT exactVersion 1.1.0** (γραμμή 103): δεν είναι parity signal του sweep· η επαλήθευση γίνεται στο P1-T1/P1-T2 (DAT delta 1.0.1→1.1.0).
- **Name-collision limitation (ανακαλύφθηκε στο G4):** το VB `SettingsView` (γραμμή 94) δεν εμφανίζεται ως gap στο sweep, επειδή το R0lling έχει ήδη `struct SettingsView: View` στο `Sources/R0lling/UI/SettingsView.swift` — name-based parity θεωρεί το όνομα «καλυμμένο». Η semantic επαλήθευση γίνεται στο P6-T2 (settings consolidation: AddCustomModeView/RayBanInstructionsView πρέπει να ενσωματωθούν στο υπάρχον SettingsView).
- Ενημέρωση του πίνακα: **orchestrator** μετά από κάθε phase sweep (βλ. `docs/MERGE_PARITY_PROTOCOL.md`). Καμία γραμμή δεν διαγράφεται — μόνο status change (MISSING→PORTED→VERIFIED) με evidence.