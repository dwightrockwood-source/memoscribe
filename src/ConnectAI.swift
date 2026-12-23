import SwiftUI
import AppKit

struct ConnectAIView: View {
    @AppStorage("apiEnabled") var apiEnabled = false
    @State var key = Prefs.apiKey
    @State var copied = ""
    @ObservedObject var server = APIServer.shared
    var url: String { "http://127.0.0.1:\(Prefs.apiPort)" }
    var mcpPath: String { Paths.resources.appendingPathComponent("memoscribe-mcp").path }
    var snippet: String {
        prettyJSON(["mcpServers": ["memoscribe": ["command": mcpPath]]])
    }
    func copy(_ s: String, _ what: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        copied = what; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if copied == what { copied = "" } }
    }
    func row(_ title: String, _ value: String, _ what: String) -> some View {
        HStack {
            Text(title).frame(width: 90, alignment: .leading)
            Text(value).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer()
            Button(copied == what ? "Copied" : "Copy") { copy(value, what) }
        }
    }
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 14) {
            Text("Let an AI app read your memos").font(.headline)
            Text("Two ways, both free and only on this Mac. The AI can read your transcripts, notes, to-dos and search them. Nothing is uploaded by MemoScribe.").font(.callout).foregroundStyle(.secondary)
            GroupBox("1. MCP (Claude Desktop, ChatGPT desktop, Cursor, Grok Bot...)") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Paste this into the AI app's MCP settings, then restart it.").font(.caption).foregroundStyle(.secondary)
                    Text(snippet).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.06)).cornerRadius(6)
                    HStack { Button(copied == "mcp" ? "Copied" : "Copy MCP config") { copy(snippet, "mcp") }; Spacer() }
                }.padding(6)
            }
            GroupBox("2. Web API (for any program)") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Turn on the local web API", isOn: $apiEnabled)
                        .onChange(of: apiEnabled) { on in if on { APIServer.shared.start() } else { APIServer.shared.stop() } }
                    Text(server.status).font(.caption).foregroundStyle(.secondary)
                    row("API URL", url, "url")
                    HStack {
                        Text("API key").frame(width: 90, alignment: .leading)
                        Text(String(key.prefix(7)) + String(repeating: "•", count: 16)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        Spacer()
                        Button(copied == "key" ? "Copied" : "Copy") { copy(key, "key") }
                        Button("New key") { Prefs.apiKey = Prefs.newAPIKey(); key = Prefs.apiKey; copied = "" }
                    }
                    Text("Send the key with every request:  curl -H \"Authorization: Bearer YOUR_KEY\" \(url)/api/memos/latest").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Making a new key stops the old one from working.").font(.caption).foregroundStyle(.secondary)
                }.padding(6)
            }
        }.padding(20) }.frame(height: 470)
    }
}
