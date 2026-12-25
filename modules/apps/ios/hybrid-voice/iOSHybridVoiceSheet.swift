#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Thumb-zone hybrid streaming voice capture sheet using `HybridVoiceCoordinator`,
/// `FocalSprings`, and `FocalHaptics`. Preserves collapsible `rawTranscript` and blocks
/// cloud dispatch when `#private` / `@local` markers are present.
struct iOSHybridVoiceSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    var onSubmitted: ((VoiceCaptureResult) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var captureState: VoiceCaptureState = .idle
    @State private var liveTranscript = ""
    @State private var isPressingMic = false
    @State private var showRawTranscript = false
    @State private var privacyWarningTriggered = false
    @State private var lastDuration: Double = 0
    @State private var savedTaskNotice: String?
    @State private var voiceCoordinator: HybridVoiceCoordinator
    private let adapter: iOSVoiceCaptureAdapter

    init(
        coordinator: AppCoordinator,
        remoteASR: (any SpeechTranscriptionPort)? = nil,
        adapter: iOSVoiceCaptureAdapter = iOSVoiceCaptureAdapter(),
        onSubmitted: ((VoiceCaptureResult) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.adapter = adapter
        self.onSubmitted = onSubmitted
        let resolvedASR: any SpeechTranscriptionPort = remoteASR ?? adapter
        _voiceCoordinator = State(initialValue: HybridVoiceCoordinator(remoteASR: resolvedASR))
    }

    private var detectedPrivacyMarkers: [String] {
        TriageProposalDecoder.extractPrivacyMarkers(from: liveTranscript, tags: [])
    }

    private var hasPrivacyFence: Bool { !detectedPrivacyMarkers.isEmpty }

    var body: some View {
        VStack(spacing: 14) {
            Capsule()
                .fill(FocalColorPalette.tertiaryText.color.opacity(0.4))
                .frame(width: 36, height: 4)
                .padding(.top, 8)
            headerRow
            transcriptCard
            if hasPrivacyFence {
                SurfaceCard(tier: .tier2, padding: 10) {
                    Label("检测到 #private/@local：仅保留本地转写，严禁上云精炼", systemImage: "lock.shield.fill")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.privateFence.color)
                }
            }
            if case .completed(let result) = captureState {
                completedResultCard(result)
            } else if case .failed(let reason) = captureState {
                SurfaceCard(tier: .tier2, padding: 10) {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.statusBlocked.color)
                }
            }
            Spacer(minLength: 4)
            thumbControlZone
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .onChange(of: hasPrivacyFence) { _, locked in
            if locked && !privacyWarningTriggered { privacyWarningTriggered = true; FocalHaptics.play(.warning) }
            else if !locked { privacyWarningTriggered = false }
        }
        .onDisappear { Task { await adapter.cancelCapture() } }
    }

    private var headerRow: some View {
        HStack {
            Label("端云混合语音入箱", systemImage: "waveform.and.mic")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Spacer()
            if lastDuration > 0 {
                BorderlessPill(text: String(format: "%.1fs", lastDuration), tint: FocalColorPalette.secondaryText.color, isMonospacedNumeric: true)
            }
            Button("关闭") { dismiss() }.font(FocalTypography.caption)
        }
    }

    private var transcriptCard: some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(phaseLabel)
                    .font(FocalTypography.caption)
                    .foregroundStyle(phaseTint)
                TextField("按住下方按钮说话，或直接输入补充…", text: $liveTranscript, axis: .vertical)
                    .font(FocalTypography.body)
                    .lineLimit(3...6)
            }
        }
    }

    private func completedResultCard(_ result: VoiceCaptureResult) -> some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                BorderlessPill(
                    text: result.circuitBreakerSkipped ? "仅本地完成" : (result.usedCloudRefinement ? "云端已精炼" : "本地降级"),
                    systemImage: result.circuitBreakerSkipped ? "lock.fill" : "checkmark.circle.fill",
                    tint: result.circuitBreakerSkipped ? FocalColorPalette.privateFence.color : FocalColorPalette.statusDone.color
                )
                Text(result.mergedTranscript).font(FocalTypography.bodyMedium).foregroundStyle(FocalColorPalette.primaryText.color)
                if let savedTaskNotice {
                    Text(savedTaskNotice)
                        .font(FocalTypography.caption)
                        .foregroundStyle(
                            coordinator.activeSpace != nil
                                ? FocalColorPalette.statusDone.color
                                : FocalColorPalette.priorityP1.color
                        )
                }
                DisclosureGroup("查看本地原文 (rawTranscript)", isExpanded: $showRawTranscript) {
                    Text(result.rawTranscript.isEmpty ? "（无本地原文）" : result.rawTranscript)
                        .font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color).padding(.top, 4)
                }
                .font(FocalTypography.caption)
            }
        }
    }

    private var thumbControlZone: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(isPressingMic ? FocalColorPalette.accent.color.opacity(0.24) : FocalColorPalette.surface(for: .tier2, scheme: colorScheme))
                    .frame(width: isPressingMic ? 104 : 84, height: isPressingMic ? 104 : 84)
                Circle()
                    .fill(hasPrivacyFence ? FocalColorPalette.privateFence.color : FocalColorPalette.accent.color)
                    .frame(width: 72, height: 72)
                Image(systemName: isPressingMic ? "waveform" : "mic.fill")
                    .font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
            }
            .animation(FocalSprings.fluid, value: isPressingMic)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressingMic else { return }
                        isPressingMic = true; FocalHaptics.play(.softImpact)
                        Task { await beginVoiceCapture() }
                    }
                    .onEnded { _ in
                        guard isPressingMic else { return }
                        isPressingMic = false; FocalHaptics.playSelectionTick()
                        Task { await finishVoiceCaptureAndSubmit() }
                    }
            )
            .accessibilityLabel("按住说话，松手提交入箱")

            HStack(spacing: 14) {
                Text(isPressingMic ? "松手提交入箱" : "按住说话 · 松手入箱")
                    .font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
                if !liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isPressingMic {
                    Button("直接入箱") { Task { await submitDraftText() } }
                        .font(FocalTypography.caption).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var phaseLabel: String {
        switch captureState {
        case .idle: return "就绪"
        case .recording: return "正在流式采集…"
        case .transcribingLocal: return "本地转写收敛中…"
        case .refiningCloud: return "云端 ASR 精炼中…"
        case .completed: return "已入箱"
        case .failed: return "采集异常（可手动补充）"
        }
    }

    private var phaseTint: Color {
        switch captureState {
        case .recording, .refiningCloud: return FocalColorPalette.accent.color
        case .completed: return FocalColorPalette.statusDone.color
        case .failed: return FocalColorPalette.statusBlocked.color
        default: return FocalColorPalette.tertiaryText.color
        }
    }

    private func beginVoiceCapture() async {
        liveTranscript = ""
        showRawTranscript = false
        let auth = await adapter.requestPermissions()
        if case .failure(let error) = auth {
            captureState = .failed(reason: error.localizedDescription)
            await voiceCoordinator.fail(reason: error.localizedDescription)
            FocalHaptics.play(.warning)
            return
        }
        do {
            try await voiceCoordinator.beginRecording()
            captureState = .recording
            try await adapter.startStreaming { partial in
                Task { @MainActor in liveTranscript = partial }
            }
        } catch {
            captureState = .failed(reason: error.localizedDescription)
            await voiceCoordinator.fail(reason: error.localizedDescription)
            FocalHaptics.play(.warning)
        }
    }

    private func finishVoiceCaptureAndSubmit() async {
        let payload = await adapter.stopAndFinalize()
        lastDuration = payload.durationSeconds
        let raw = payload.rawTranscript.isEmpty ? liveTranscript : payload.rawTranscript
        await finalizeAndDispatch(raw: raw, audioData: payload.audioData)
    }

    private func submitDraftText() async {
        let raw = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        await finalizeAndDispatch(raw: raw, audioData: Data(raw.utf8))
    }

    private func finalizeAndDispatch(raw: String, audioData: Data) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { await voiceCoordinator.cancel(); captureState = .idle; return }
        try? await voiceCoordinator.markTranscribingLocal()
        captureState = .transcribingLocal
        let result = await voiceCoordinator.finalizeCapture(rawTranscript: trimmed, audioData: audioData, tags: detectedPrivacyMarkers, isPrivate: hasPrivacyFence)
        withAnimation(FocalSprings.snappy) { captureState = .completed(result); liveTranscript = result.mergedTranscript }
        FocalHaptics.play(.statusDone)
        savedTaskNotice = await iOSVoiceInboxDispatcher.dispatch(
            result: result,
            fallbackTranscript: trimmed,
            privacyMarkers: detectedPrivacyMarkers,
            coordinator: coordinator
        )
        onSubmitted?(result)
    }
}
#endif
