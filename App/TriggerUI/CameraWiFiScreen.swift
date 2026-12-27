import SwiftUI
import TriggerKit

struct CameraWiFiScreen: View {
    @ObservedObject var exposure: ExposureControl
    @ViewState private var confirmingRemoval = false

    var body: some View {
        AtlasScreen(title: "Camera Wi-Fi") {
            WatchScroll {
                VStack(alignment: .leading, spacing: 8) {
                    switch exposure.isRefreshing ? .loading : exposure.status {
                    case .notSetUp:
                        Text("Connect camera Wi-Fi").font(.headline)
                        Text("Enable Camera Control API on the camera. Join its network, then enter its address.")
                            .font(.footnote)
                    case .loading:
                        ProgressView()
                        Text("Checking camera…").font(.headline)
                    case .ready:
                        Text(exposure.reachable ? "Camera connected" : "Camera offline").font(.headline)
                        Text(exposure.address).font(.footnote.monospaced())
                        if !exposure.useHTTPS {
                            Text("Unencrypted HTTP · This session only").font(.caption2).foregroundStyle(.orange)
                        }
                    case .failed(let reason):
                        Text("Check connection").font(.headline)
                        Text(reason).font(.footnote)
                        Button { exposure.refresh() } label: { CapturePill("Try again") }
                            .buttonStyle(.plain)
                    }
                    NavigationLink {
                        CameraAddressScreen(exposure: exposure)
                    } label: {
                        CapturePill(exposure.address.isEmpty ? "Enter address" : "Edit connection", arrow: true)
                    }
                    .buttonStyle(.plain)
                    if !exposure.address.isEmpty {
                        Button("Forget Wi-Fi", role: .destructive) { confirmingRemoval = true }
                            .confirmationDialog("Remove this Wi-Fi connection?", isPresented: $confirmingRemoval) {
                                Button("Forget Wi-Fi", role: .destructive) { exposure.forgetCamera() }
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }
}

private struct CameraAddressScreen: View {
    @ObservedObject var exposure: ExposureControl
    @ViewState private var address: String
    @ViewState private var secure: Bool
    @ViewState private var login: Bool
    @ViewState private var username = ""
    @ViewState private var password = ""
    @ViewState private var confirmedHTTP = false
    @Environment(\.dismiss) private var dismiss

    init(exposure: ExposureControl) {
        self.exposure = exposure
        _address = State(initialValue: exposure.address)
        _secure = State(initialValue: exposure.useHTTPS)
        _login = State(initialValue: exposure.requiresLogin)
    }

    private var valid: Bool {
        guard CameraEndpoint(address, useHTTPS: secure) != nil else { return false }
        if !secure { return confirmedHTTP }
        return !login || (!username.isEmpty && !password.isEmpty)
    }

    var body: some View {
        AtlasScreen(title: "Connection") {
            WatchScroll {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Address and port").font(.footnote)
                    TextField(secure ? "192.168.1.60:443" : "192.168.1.60:8080", text: $address)
                        .textContentType(.URL)
                    Text("Use the port shown by the camera for the selected protocol.").font(.caption2)
                    Toggle("HTTPS", isOn: $secure)
                        .onChange(of: secure) { _, _ in
                            confirmedHTTP = false
                            password = ""
                        }
                    if secure {
                        Toggle("Camera login", isOn: $login)
                        if login {
                            TextField("Username", text: $username)
                            SecureField("Password", text: $password)
                            Text("Login lasts until the app quits or you forget the camera.").font(.caption2)
                        }
                    } else {
                        Text("HTTP sends controls and live view without encryption. Use only on an isolated camera network. No login or saved address.")
                            .font(.footnote).foregroundStyle(.orange)
                        Toggle("Allow this session", isOn: $confirmedHTTP)
                    }
                    if !address.isEmpty && CameraEndpoint(address, useHTTPS: secure) == nil {
                        Text(secure ? "Enter a host and optional port, without a URL." : "Use a private IPv4 address.")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    Button {
                        let authenticate = secure && login
                        if exposure.configure(address: address, useHTTPS: secure,
                                              username: authenticate ? username : "",
                                              password: authenticate ? password : "") {
                            password = ""
                            dismiss()
                        }
                    } label: { CapturePill("Connect", prominent: true) }
                        .buttonStyle(.plain)
                        .disabled(!valid)
                }
                .font(.footnote)
            }
        }
    }
}
