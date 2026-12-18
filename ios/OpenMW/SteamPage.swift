// The setup assistant's Steam page (SQ019, Steam.swift): sign in with the password (then Steam Guard) or a QR code for
// the Steam app, the library check, the language, the download; back to the Game Data page once the game data is in
// Data and Config.

#if STEAM_DOWNLOAD
import SwiftUI

struct SteamPage: View {
    let setup: Setup
    let done: () -> Void
    @State private var account = ""
    @State private var password = ""
    @State private var code = ""
    @State private var withQR = false

    var body: some View {
        @Bindable var steam = setup.steam
        Form {
            switch steam.stage {
            case .connecting:
                Section { ProgressView("Connecting to Steam…") }
            case .checking:
                Section { ProgressView("Checking your Steam library…") }
            case .signIn:
                signInSections(steam)
            case .notOwned:
                accountSection(steam)
                Section("Morrowind") {
                    Text("Morrowind is not in the library of this Steam account.")
                }
            case .ready, .downloading:
                accountSection(steam)
                Section {
                    Picker("Language", selection: $steam.language) {
                        ForEach(SteamConfig.languages) { Text($0.rawValue) }
                    }
                    .disabled(steam.stage == .downloading)
                    if let size = steam.size(of: steam.language) {
                        LabeledContent("Size on Steam", value: Int64(size).formatted(.byteCount(style: .file)))
                    }
                    if let free = steam.freeSpace {
                        LabeledContent("Free Space", value: free.formatted(.byteCount(style: .file)))
                    }
                } header: {
                    Text("Morrowind")
                } footer: {
                    Text(
                        "Morrowind with Tribunal and Bloodmoon in the language of your copy. Only the Data Files folder "
                            + "and Morrowind.ini are downloaded, into Data and Config; other files in Data stay.")
                }
                download(steam)
            case .failed(let message):
                Section("Steam") {
                    Text(message)
                    Button("Try Again") { steam.connect() }
                }
            }
        }
        .navigationTitle("Steam")
        .navigationBarBackButtonHidden(steam.stage == .downloading)
        .onAppear { steam.start() }
        .onChange(of: steam.finished) { _, finished in
            if finished {
                setup.language = steam.language
                done()
            }
        }
    }

    private func accountSection(_ steam: SteamDownload) -> some View {
        Section("Steam Account") {
            LabeledContent("Signed In", value: steam.persona ?? "Yes")
            Button("Sign Out", role: .destructive) { steam.signOut() }
                .disabled(steam.stage == .downloading)
        }
    }

    @ViewBuilder
    private func signInSections(_ steam: SteamDownload) -> some View {
        if let prompt = steam.guardPrompt {
            Section {
                TextField("Code", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .textContentType(.oneTimeCode)
                    .onSubmit { sendCode(steam) }
                Button("Send Code") { sendCode(steam) }
                    .disabled(code.isEmpty)
                Button("Cancel", role: .cancel) { steam.cancelSignIn() }
            } header: {
                Text("Steam Guard")
            } footer: {
                Text(prompt)
            }
        } else if withQR && steam.signingIn {
            Section {
                HStack {
                    Spacer()
                    Group {
                        if let image = steam.qr {
                            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(width: 220, height: 220)
                    .padding(12)
                    .background(Color.white)
                    .accessibilityLabel("Steam sign-in QR code")
                    Spacer()
                }
                Button("Cancel", role: .cancel) { steam.cancelSignIn() }
            } header: {
                Text("With the Steam App")
            } footer: {
                Text(
                    steam.qrScanned
                        ? "Scanned. Approve the sign-in in the Steam app."
                        : "Scan the code with the Steam app on your phone: Steam Guard > Scan a QR code.")
            }
        } else {
            Section {
                TextField("Account Name", text: $account)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .onSubmit { signIn(steam) }
                Button(steam.signingIn ? "Signing In…" : "Sign In") { signIn(steam) }
                    .disabled(account.isEmpty || password.isEmpty || steam.signingIn)
            } header: {
                Text("Sign In to Steam")
            } footer: {
                Text(
                    "OpenMW downloads the game data from your Steam library: sign in with the account that owns "
                        + "Morrowind. Your password goes only to Steam and is never stored.")
            }
            Section("With the Steam App") {
                Button("Show QR Code") {
                    withQR = true
                    steam.signInWithQR()
                }
                .disabled(steam.signingIn)
            }
        }
        if let error = steam.signInError {
            Section {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func download(_ steam: SteamDownload) -> some View {
        Section {
            if steam.stage == .downloading {
                if let progress = steam.progress, progress.bytesTotal > 0 {
                    ProgressView(value: Double(progress.bytesDone), total: Double(progress.bytesTotal)) {
                        Text(steam.detail ?? "Downloading…")
                    } currentValueLabel: {
                        Text(SteamDownload.progressText(progress))
                    }
                } else {
                    ProgressView(steam.detail ?? "Preparing the download…")
                }
                Button("Cancel", role: .cancel) { steam.cancel() }
            } else {
                Button(steam.canResume ? "Resume Download" : "Download") { steam.download() }
            }
            if let message = steam.message {
                Text(message)
            }
        } header: {
            Text("Download")
        } footer: {
            Text("The download goes on for a while when you leave the app. Stopped, Download continues it.")
        }
    }

    private func signIn(_ steam: SteamDownload) {
        guard !account.isEmpty, !password.isEmpty, !steam.signingIn else { return }
        steam.signIn(account: account, password: password)
        password = ""
    }

    private func sendCode(_ steam: SteamDownload) {
        guard !code.isEmpty else { return }
        steam.submit(code: code)
        code = ""
    }
}
#endif
