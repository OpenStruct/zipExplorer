import SwiftUI

/// "New Encrypted Zip": pick a password and encryption for the chosen files.
struct CompressSheet: View {
    @EnvironmentObject private var model: ExplorerModel
    let sources: [URL]

    @State private var password = ""
    @State private var confirm = ""
    @State private var encryption: ArchiveWriter.Encryption = .aes256
    @State private var reveal = false
    @FocusState private var focused: Bool

    private var needsPassword: Bool { encryption != .none }
    private var mismatch: Bool { !confirm.isEmpty && confirm != password }
    private var canCreate: Bool { !needsPassword || (!password.isEmpty && password == confirm) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New encrypted zip").font(.headline)
                    Text(summary).foregroundStyle(.secondary).lineLimit(2)
                }
            }

            Picker("Encryption", selection: $encryption) {
                ForEach(ArchiveWriter.Encryption.allCases) { Text($0.label).tag($0) }
            }

            if needsPassword {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        field("Password", text: $password).focused($focused)
                        Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                            .buttonStyle(.borderless)
                            .help(reveal ? "Hide password" : "Show password")
                    }
                    field("Confirm password", text: $confirm)
                    HStack(spacing: 6) {
                        StrengthMeter(score: PasswordStrength.score(password))
                        Text(mismatch ? "Passwords don't match" : PasswordStrength.label(password))
                            .font(.caption)
                            .foregroundStyle(mismatch ? .red : .secondary)
                    }
                }
                if encryption == .zipCrypto {
                    Label("ZipCrypto can be cracked with free tools. Use it only when the other person's app can't open AES.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Anyone can still see the file names inside; only the contents are encrypted.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.compressSources = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Create Zip…") { model.compress(sources, password: needsPassword ? password : "", encryption: encryption) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private var summary: String {
        if sources.count == 1 { return sources[0].lastPathComponent }
        return "\(sources.count) items: " + sources.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
            + (sources.count > 3 ? "…" : "")
    }

    @ViewBuilder private func field(_ title: String, text: Binding<String>) -> some View {
        Group {
            if reveal { TextField(title, text: text) } else { SecureField(title, text: text) }
        }
        .textFieldStyle(.roundedBorder)
    }
}

enum PasswordStrength {
    /// 0–4, a rough estimate from length and character variety.
    static func score(_ p: String) -> Int {
        guard !p.isEmpty else { return 0 }
        var classes = 0
        if p.rangeOfCharacter(from: .lowercaseLetters) != nil { classes += 1 }
        if p.rangeOfCharacter(from: .uppercaseLetters) != nil { classes += 1 }
        if p.rangeOfCharacter(from: .decimalDigits) != nil { classes += 1 }
        if p.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) != nil { classes += 1 }
        switch (p.count, classes) {
        case (16..., _), (12..., 3...): return 4
        case (12..., _), (10..., 3...): return 3
        case (8..., 2...): return 2
        default: return 1
        }
    }

    static func label(_ p: String) -> String {
        ["", "Weak", "Fair", "Good", "Strong"][score(p)]
    }
}

private struct StrengthMeter: View {
    let score: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4) { i in
                Capsule().fill(i < score ? color : Color.secondary.opacity(0.2)).frame(width: 22, height: 4)
            }
        }
    }
    private var color: Color { [Color.red, .red, .orange, .yellow, .green][score] }
}
