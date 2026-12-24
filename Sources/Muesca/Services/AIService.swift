import Foundation
import Security
import Combine

/// Clave de API en el Llavero del usuario (nunca en UserDefaults ni en disco plano).
enum Keychain {
    private static let service = "com.ragnaruci.muesca"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Asistente de IA en el notch: Claude por la API de mensajes, en streaming para
/// que el texto vaya apareciendo. Swift no tiene SDK oficial de Anthropic, así que
/// se usa HTTP directo (forma documentada en la skill claude-api, curl/examples.md).
final class AIService: ObservableObject {
    static let shared = AIService()

    struct Msg: Identifiable, Equatable { let id = UUID(); var role: String; var text: String }

    @Published private(set) var messages: [Msg] = []
    @Published private(set) var busy = false
    @Published var error: String?

    private var task: Task<Void, Never>?

    var hasKey: Bool { !(Keychain.get("anthropic") ?? "").isEmpty }

    func reset() { task?.cancel(); messages = []; busy = false; error = nil }

    func cancel() { task?.cancel(); busy = false }

    func ask(_ prompt: String) {
        let q = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        guard let key = Keychain.get("anthropic"), !key.isEmpty else {
            error = "Falta la clave de API de Anthropic (Ajustes → IA)."
            return
        }
        error = nil
        messages.append(Msg(role: "user", text: q))
        messages.append(Msg(role: "assistant", text: ""))
        busy = true
        let history = messages.dropLast().map { ["role": $0.role, "content": $0.text] }
        let d = UserDefaults.standard
        let model = d.string(forKey: Pref.aiModel) ?? "claude-opus-5-5"
        let system = d.string(forKey: Pref.aiSystemPrompt) ?? ""

        task = Task { [weak self] in
            await self?.stream(key: key, model: model, system: system, history: Array(history))
        }
    }

    private func stream(key: String, model: String, system: String, history: [[String: String]]) async {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "stream": true,
            "system": system,
            "messages": history,
        ]
        // Respuestas de chat cortas: esfuerzo bajo = más rápido y barato.
        if model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-sonnet-5") || model.hasPrefix("claude-fable") || model.hasPrefix("claude-haiku-5") {
            body["output_config"] = ["effort": "low"]
        }
        // Si el clasificador de seguridad rechaza, la API reintenta sola con otro modelo.
        if model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-fable") || model.hasPrefix("claude-sonnet-5-5") {
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (bytes, resp) = try await URLSession.shared.bytes(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                var raw = ""
                for try await line in bytes.lines { raw += line }
                let msg = (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                    .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? "HTTP \(http.statusCode)"
                await finish(error: msg)
                return
            }
            for try await line in bytes.lines {
                if Task.isCancelled { break }
                guard line.hasPrefix("data: "),
                      let obj = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else { continue }
                switch obj["type"] as? String {
                case "content_block_delta":
                    if let delta = obj["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                       let t = delta["text"] as? String {
                        await append(t)
                    }
                case "message_delta":
                    if let d = obj["delta"] as? [String: Any], d["stop_reason"] as? String == "refusal" {
                        await append("\n\n(El modelo no quiso responder a esto.)")
                    }
                case "error":
                    let m = (obj["error"] as? [String: Any])?["message"] as? String ?? "Error de la API"
                    await finish(error: m)
                    return
                default: break
                }
            }
            await finish(error: nil)
        } catch {
            await finish(error: Task.isCancelled ? nil : error.localizedDescription)
        }
    }

    @MainActor private func append(_ t: String) {
        guard !messages.isEmpty else { return }
        messages[messages.count - 1].text += t
    }

    @MainActor private func finish(error: String?) {
        busy = false
        if let error {
            self.error = error
            if messages.last?.text.isEmpty == true { messages.removeLast(); if messages.last?.role == "user" { messages.removeLast() } }
        }
    }
}
