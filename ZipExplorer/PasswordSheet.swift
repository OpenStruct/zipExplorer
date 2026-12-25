import SwiftUI

struct PasswordSheet: View {
    @EnvironmentObject private var model: ExplorerModel
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var reveal = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enter password").font(.headline)
                    Text("“\(model.title)” is encrypted.").foregroundStyle(.secondary)
                }
            }

            HStack {
                Group {
                    if reveal { TextField("Password", text: $password) }
                    else { SecureField("Password", text: $password) }
                }
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
                Button { reveal.toggle(); focused = true } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help(reveal ? "Hide password" : "Show password")
            }

            if let error = model.passwordError {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red).font(.callout)
            }

            HStack {
                if model.isCheckingPassword { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Unlock", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || model.isCheckingPassword)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { focused = true }
        .onChange(of: model.passwordError) {
            if model.passwordError != nil { password = ""; focused = true }
        }
    }

    private func submit() {
        guard !password.isEmpty else { return }
        model.submitPassword(password)
    }
}
