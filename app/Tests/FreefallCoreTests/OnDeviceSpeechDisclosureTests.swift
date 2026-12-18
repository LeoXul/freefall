import Testing
@testable import FreefallCore

/// The on-device speech fallback sends nothing, and the disclosure page says so.
@Suite struct OnDeviceSpeechDisclosureTests {
    @Test func theDisclosureNamesAppleSpeechAsOnThisMac() {
        #expect(Disclosure.onDeviceSpeech.contains("Apple 本机语音识别在此 Mac 上完成"))
        #expect(Disclosure.onDeviceSpeech.contains("不会向任何服务器发送数据"))
        // It is never a recipient: the company list stays what the models send to.
        #expect(!Disclosure.recipients(provider: "OpenAI", model: nil, liveProvider: nil, openAIKey: true).contains("Apple"))
    }
}
