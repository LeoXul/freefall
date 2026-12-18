import FreefallClient
import FreefallCore
import SwiftUI

/// Step 3, Voice: the talk shortcut, then speech to text. The on-device
/// models are the installer from Settings > Voice (`SpeechModels`): size,
/// installed state, the recommended default, download progress and Cancel.
/// Nothing downloads until the user picks a model, and nothing is bundled in
/// the DMG; every file is checked against its SHA-256 by the brain before it
/// counts. Continuing with no model is fine: speech then goes to the cloud,
/// or the user types instead.
extension OnboardingView {
    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("按住").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
                if state.companion.talk == .defaultTalk {
                    OBKeycap(text: "⌃ control")
                    Text("+").font(.title3).foregroundStyle(OB.ink2)
                    OBKeycap(text: "空格键")
                } else {
                    OBKeycap(text: state.companion.talk.display)
                }
                Text("即可在任何应用中说话。").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
            }
            .accessibilityElement(children: .ignore)
            .obLabel("在任何应用中按住 \(state.companion.talk.words) 即可说话。可在「设置」>「快捷键」中更改。")

            speechModelList

            OBSwitch(title: "同时朗读回复", detail: "默认关闭。回复始终以文字显示，开启后还会朗读出来。",
                     isOn: $state.voiceOn, hint: "开启或关闭朗读。回复始终以文字显示。")
            if state.voiceOn {
                HStack(spacing: 12) {
                    OBSegments(label: "朗读声音", options: [(SpeechSettings.Engine.system, "在本机运行"), (.openai, "OpenAI")],
                               selection: Binding(get: { state.voiceEngine }, set: { e in
                                   state.voiceEngine = e
                                   state.voiceName = ""
                               }))
                    Button { state.playTestReply() } label: {
                        Label("试听回复", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("试听回复", hint: "用所选声音朗读示例，无需麦克风。")
                }
                Text(voiceNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if !isStatic { speech.refresh() } }
    }

    var voiceNote: String {
        if state.voiceEngine == .system { return "在本机朗读，不会向外发送数据。" }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? "每条回复的文字都会发送给 OpenAI。" : "需要 OpenAI 密钥。设置前将使用本机朗读。"
    }

    // MARK: Speech to text

    @ViewBuilder var speechModelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("语音转文字").font(.system(.headline)).foregroundStyle(OB.ink)
                .obLabel("语音转文字").accessibilityAddTraits(.isHeader)
            if !speech.available {
                Text("本机语音识别需要推理服务使用 Python 3.12 或 3.13。你可以使用云端识别，或稍后在「设置」>「语音」中配置。")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text("此推理服务不含本机语音识别功能。Freefall.dmg 已包含此功能。你也可以使用云端识别。")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14) }
                    speechRow(m)
                }
                Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14)
                cloudRow
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(OB.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(OB.line, lineWidth: 1))
            Text(speechNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var speechNote: String {
        state.speechModel.isEmpty
            ? "选择模型后才会开始下载。也可以先继续，稍后在「设置」>「语音」中选择。"
            : "录音保留在本机，因此实时模式会保持关闭。转写后的文字仍会发送给所选模型。"
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(spacing: 12) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(inUse ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                    Text(m.id == "whisper:turbo" ? "中文推荐 · \(m.size)" : m.size).font(.callout).foregroundStyle(OB.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        OBProgressBar(value: p).frame(width: 180)
                        Text("正在下载 \(Int(p * 100))%").font(.callout.monospacedDigit()).foregroundStyle(OB.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(SpeechModels.errorText(why)).font(.callout).foregroundStyle(OB.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.note).font(.callout).foregroundStyle(OB.ink2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder func speechAction(_ m: LocalSpeechModel, _ s: SpeechModelState, inUse: Bool) -> some View {
        switch s {
        case .checking, .unavailable:
            if speech.available && !speech.needsRuntime && !isStatic { ProgressView().controlSize(.small) }
        case .missing, .failed:
            Button(s == .missing ? "下载" : "重试") { download(m) }
                .buttonStyle(OBSecondaryButton())
                .disabled(speech.working != nil || speech.needsRuntime || !speech.available)
                .obControl("下载 \(m.name)", hint: "从 Hugging Face 一次性下载 \(m.size) 并逐一验证文件。之后录音将保留在本机。")
        case .downloading:
            Button("取消") { speech.cancel() }
                .buttonStyle(OBSecondaryButton())
                .obControl("取消下载", hint: "停止下载 \(m.name)，并移除未下载完整的文件。")
        case .ready:
            if inUse {
                OBStatusTag(on: true, onText: "使用中").obLabel("\(m.name)，使用中")
            } else {
                Button("使用") { state.speechModel = m.id }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("使用 \(m.name)", hint: "已在本机安装，可在本机将语音转成文字。")
            }
        }
    }

    func download(_ m: LocalSpeechModel) {
        speech.install(m.id) { [state] in state.speechModel = m.id }
    }

    var cloudRow: some View {
        let on = state.speechModel.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "cloud")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("云端").font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                Text("无需下载。录音会随请求发送给你同意的服务商。")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                OBStatusTag(on: true, onText: "使用中").obLabel("正在使用云端语音识别")
            } else {
                Button("使用") { state.speechModel = "" }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("使用云端语音识别", hint: "录音会随请求发送到云端，不会仅保留在本机。")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// A thin progress bar drawn in SwiftUI (so it also renders to PNG).
struct OBProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(OB.line)
                Capsule().fill(OB.action).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("下载进度")
        .accessibilityValue("\(Int(value * 100))%")
    }
}
