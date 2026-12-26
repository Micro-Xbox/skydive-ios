import AVFoundation
import Foundation
@preconcurrency import Speech
import SwiftUI

/// A second consumer of the existing RemoteIO microphone samples. There is no
/// separate recorder, recognition server, transcript log or command parser.
@MainActor final class OnDeviceCaptions {
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var pump: Task<Void,Never>?
    private var restart: Task<Void,Never>?
    private var erase: Task<Void,Never>?
    private var token = UUID()
    private var failures = 0
    private var report: ((String,String) -> Void)?
    private var enable: ((Bool) -> Void)?
    private var read: ((UnsafeMutablePointer<Int16>) -> Int)?
    private var lastText = ""

    func start(enable: @escaping (Bool) -> Void,
               read: @escaping (UnsafeMutablePointer<Int16>) -> Int,
               report: @escaping (String,String) -> Void) {
        stop()
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey:"pad.localCaptions") else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            report("","字幕未获语音识别授权"); return
        }
        let identifier = defaults.string(forKey:"pad.recognitionLanguage") == "en-US" ? "en-US" : "zh-CN"
        guard let engine = SFSpeechRecognizer(locale:Locale(identifier:identifier)),
              engine.supportsOnDeviceRecognition else {
            report("","本机不支持所选离线识别，未启用云端识别"); return
        }
        engine.queue = .main
        self.enable = enable
        self.read = read
        self.report = report
        self.recognizer = engine
        failures = 0
        enable(true)
        listen()
    }

    private func listen() {
        guard let recognizer, recognizer.supportsOnDeviceRecognition,
              SFSpeechRecognizer.authorizationStatus() == .authorized,
              let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:48000,
                                         channels:1,interleaved:false) else {
            unavailable(); return
        }
        let id = UUID()
        token = id
        let input = SFSpeechAudioBufferRecognitionRequest()
        input.requiresOnDeviceRecognition = true
        input.shouldReportPartialResults = true
        input.taskHint = .dictation
        input.addsPunctuation = true
        input.contextualStrings = ["Skydive","ChatGPT","iPad","LocalDevVPN","SideStore","微信","备忘录"]
        request = input
        recognition = recognizer.recognitionTask(with:input) { [weak self] result,error in
            let text = result?.bestTranscription.formattedString
            let failed = error != nil
            let ended = result?.isFinal == true || failed
            Task { @MainActor in
                guard let self, self.token == id else { return }
                if let text, !text.isEmpty {
                    self.failures = 0
                    self.present(String(text.suffix(180)))
                }
                if ended { self.rotate(failed:failed) }
            }
        }
        pump = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(80)) } catch { return }
                guard let self, self.token == id, let read = self.read, let request = self.request,
                      let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:9600),
                      let destination = pcm.int16ChannelData?[0] else { return }
                let count = read(destination)
                if count > 0 && count <= 9600 {
                    pcm.frameLength = AVAudioFrameCount(count)
                    request.append(pcm)
                }
            }
        }
    }

    private func present(_ text: String) {
        guard text != lastText else { return }
        lastText = text
        report?(text,"")
        erase?.cancel()
        erase = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(7)) } catch { return }
            self?.lastText = ""
            self?.report?("","")
        }
    }

    private func rotate(failed: Bool) {
        token = UUID()
        pump?.cancel(); pump = nil
        request?.endAudio(); request = nil
        recognition = nil
        failures = failed ? failures + 1 : 0
        guard failures <= 3 else { unavailable(); return }
        restart?.cancel()
        restart = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(failed ? 350 : 40)) } catch { return }
            self?.listen()
        }
    }

    private func unavailable() {
        let update = report
        stop()
        update?("","本机语音识别暂不可用。可检查语言资源后暂停并继续。")
    }

    func stop() {
        token = UUID()
        enable?(false)
        pump?.cancel(); pump = nil
        restart?.cancel(); restart = nil
        erase?.cancel(); erase = nil
        request?.endAudio(); request = nil
        recognition?.cancel(); recognition = nil
        recognizer = nil
        lastText = ""
        report?("","")
        report = nil; enable = nil; read = nil
    }
}

struct CaptionPreferences: View {
    @AppStorage("pad.localCaptions") private var enabled = false
    @AppStorage("pad.recognitionLanguage") private var language = "zh-CN"
    @AppStorage("pad.systemCaptions") private var systemPreview = false
    @State private var requesting = false
    @State private var problem = ""

    var body: some View {
        Section("本机语音字幕") {
            Toggle("实时识别我的声音",isOn:Binding(get:{ enabled },set:{ next in
                if !next {
                    enabled = false
                    systemPreview = false
                    problem = ""
                    return
                }
                requesting = true
                SFSpeechRecognizer.requestAuthorization { status in
                    Task { @MainActor in
                        requesting = false
                        enabled = status == .authorized
                        problem = enabled ? "" : "请在系统隐私设置中允许 Skydive 进行语音识别。"
                    }
                }
            })).disabled(requesting)
            Picker("识别语言",selection:$language) {
                Text("普通话").tag("zh-CN")
                Text("English (US)").tag("en-US")
            }
            if enabled {
                Toggle("同时在锁屏实时活动显示我的字幕",isOn:$systemPreview)
                if SFSpeechRecognizer(locale:Locale(identifier:language))?.supportsOnDeviceRecognition != true {
                    Text("此设备当前没有可用的本机识别支持。").foregroundStyle(.orange)
                }
            }
            if !problem.isEmpty { Text(verbatim:problem).foregroundStyle(.orange) }
            Text("仅在实时会话中使用本机识别，不保存转写。原会话仍与 OpenAI 共享屏幕和麦克风。隐藏回复预览也会隐藏外部字幕。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
