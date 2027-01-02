// C10 companion app — Direction A (greyscale + user accent).
// Talks to the self-hosted c10 server; with no server URL set it runs on built-in demo data.

import SwiftUI
import LocalAuthentication
import Security

@main
struct C10App: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(model.accent)
                .preferredColorScheme(.light)
        }
    }
}

enum Palette {
    static let page = Color(red: 0.929, green: 0.929, blue: 0.922)
    static let card = Color.white
    static let ink = Color(red: 0.086, green: 0.086, blue: 0.086)
    static let muted = Color(red: 0.40, green: 0.40, blue: 0.388)
    static let track = Color(red: 0.878, green: 0.878, blue: 0.867)
    static let empty = Color(red: 0.835, green: 0.835, blue: 0.820)
    static let mid = Color(red: 0.549, green: 0.549, blue: 0.533)
    static let defaultAccentHex = "D92D20"
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

enum Keychain {
    private static let service = "nz.broadleyspeaking.c10"

    static func read(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    static func write(_ key: String, _ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum AppTab: Int, CaseIterable {
    case car, chargers, trips, charges

    var icon: String {
        switch self {
        case .car: return "car.fill"
        case .chargers: return "bolt.fill"
        case .trips: return "map.fill"
        case .charges: return "list.bullet.rectangle"
        }
    }

    var label: String {
        switch self {
        case .car: return "Car"
        case .chargers: return "Chargers"
        case .trips: return "Trips"
        case .charges: return "Charge history"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var status: C10VehicleStatusResponse? {
        didSet {
            if oldValue?.location.lat != status?.location.lat || oldValue?.location.lon != status?.location.lon { measureChargers() }
        }
    }
    @Published var trips: C10TripsResponse?
    @Published var charges: C10ChargesResponse?
    @Published var chargers: [Charger] = []
    @Published var chargersError: String?
    @Published var chargersUpdatedAt: Date?
    @Published var chargersCheckedAt: Date?
    private var allChargers: [Charger] = []
    @Published var message: String?
    @Published var busy = false
    @Published var quickClimateRunning = false
    @Published var tab: AppTab = .car

    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL") }
    }
    @Published var apiToken: String {
        didSet { Keychain.write("apiToken", apiToken) }
    }
    /// Sent with each command and never stored by the server.
    @Published var pin: String {
        didSet { Keychain.write("pin", pin) }
    }
    @Published var showSignIn = false
    @Published var accentHex: String {
        didSet { UserDefaults.standard.set(accentHex, forKey: "accentHex") }
    }

    private var demo = DemoState()

    init() {
        serverURL = UserDefaults.standard.string(forKey: "serverURL") ?? ""
        apiToken = Keychain.read("apiToken")
        pin = Keychain.read("pin")
        accentHex = UserDefaults.standard.string(forKey: "accentHex") ?? Palette.defaultAccentHex
    }

    var accent: Color { Color(hex: accentHex) }

    var client: C10APIClient? {
        guard let url = Self.serverAddress(serverURL) else { return nil }
        return C10APIClient(
            baseURL: url,
            apiToken: apiToken.trimmingCharacters(in: .whitespacesAndNewlines),
            pin: pin.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func serverAddress(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil else { return nil }
        return url
    }

    /// Tokens from signing in start with c10_. Anything else is a key typed in for a home server.
    var isSignedIn: Bool { apiToken.hasPrefix("c10_") }

    /// Returns what went wrong, or nil once signed in.
    func signIn(server: String, username: String, password: String, pin: String) async -> String? {
        var address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, !address.contains("://") { address = "https://" + address }
        guard let url = Self.serverAddress(address) else { return "Enter your server's address." }
        do {
            let token = try await C10APIClient(baseURL: url).login(
                username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password, device: UIDevice.current.model
            )
            serverURL = address
            apiToken = token
            self.pin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
            await load()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        // The phone forgets its token even if the server can't be reached.
        try? await client?.logout()
        apiToken = ""
        pin = ""
        status = nil
        trips = nil
        charges = nil
        message = "You're signed out. Sign in again in Settings."
    }

    private func report(_ error: Error) {
        message = error.localizedDescription
        if case C10APIError.unauthorized = error, isSignedIn {
            apiToken = ""
            showSignIn = true
        }
    }

    var isDemo: Bool { client == nil }

    func load() async {
        guard let client else {
            applyDemo()
            return
        }
        guard !apiToken.isEmpty || serverURL.lowercased().hasPrefix("http://") else {
            message = "You're signed out. Sign in again in Settings."
            return
        }
        do {
            async let s = client.fetchStatus()
            async let t = client.fetchTrips()
            async let c = client.fetchCharges()
            let (status, trips, charges) = try await (s, t, c)
            self.status = status
            self.trips = trips
            self.charges = charges
            self.message = status.freshness.isStale ? status.freshness.warning : nil
        } catch {
            report(error)
        }
    }

    private func applyDemo() {
        status = DemoData.status(demo)
        trips = DemoData.trips()
        charges = DemoData.charges()
        message = nil
    }

    private func run(
        _ live: @escaping (C10APIClient) async throws -> C10CommandResponse,
        demo mutate: (inout DemoState) -> Void
    ) async {
        busy = true
        defer { busy = false }
        guard let client else {
            mutate(&demo)
            applyDemo()
            return
        }
        do {
            let response = try await live(client)
            if let fresh = response.status { status = fresh }
            message = response.warning
        } catch {
            report(error)
        }
    }

    /// Face ID, Touch ID or the phone's passcode, so an unlocked phone alone can't open the car.
    private func confirmOwner(_ reason: String) async -> Bool {
        if isDemo { return true }
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            message = (error as? LAError)?.code == .passcodeNotSet
                ? "Set a passcode on this phone to open the car from the app." : "Not confirmed, so nothing was sent to the car."
            return false
        }
    }

    func toggleLock() async {
        let target = !(status?.security.locked ?? true)
        if !target, await !confirmOwner("Unlock the car") { return }
        await run({ try await $0.setLocked(target) }, demo: { $0.locked = target })
    }

    func toggleBoot() async {
        let target = !(status?.security.bootOpen ?? false)
        if target, await !confirmOwner("Open the boot") { return }
        await run({ try await $0.setBootOpen(target) }, demo: { $0.bootOpen = target })
    }

    func setLimit(_ percent: Int) async {
        await run({ try await $0.setChargeLimit(percent) }, demo: { $0.limit = percent })
    }

    func quickClimate(_ mode: C10QuickClimateMode) async {
        if quickClimateRunning {
            await run({ try await $0.setClimate(active: false) }, demo: { $0.climateActive = false })
            quickClimateRunning = false
            return
        }
        await run({ try await $0.quickClimate(mode: mode, targetTempC: 21) }, demo: { $0.climateActive = true })
        quickClimateRunning = status?.climate.active ?? false
    }

    var carCoordinate: (lat: Double, lon: Double) {
        if let lat = status?.location.lat, let lon = status?.location.lon { return (lat, lon) }
        return (-41.2127, 174.9080)
    }

    func loadChargers() async {
        do {
            let latest = try await EVRoam.fetchAll()
            allChargers = latest.chargers
            chargersUpdatedAt = latest.updatedAt
            chargersCheckedAt = Date()
            chargersError = nil
            measureChargers()
        } catch {
            // Leaving the screen or the app stops a check part-way. That isn't a problem to report.
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            chargersError = chargers.isEmpty
                ? "Couldn't load the charger list: \(error.localizedDescription)"
                : "Couldn't check for updates, so this may be out of date: \(error.localizedDescription)"
        }
    }

    private func measureChargers() {
        let here = carCoordinate
        chargers = allChargers.map { charger in
            var charger = charger
            charger.distanceKm = EVRoam.distanceKm(here.lat, here.lon, charger.latitude, charger.longitude)
            return charger
        }
        .sorted { $0.distanceKm < $1.distanceKm }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showSettings = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.page.ignoresSafeArea()
            Group {
                switch model.tab {
                case .car: HomeView(showSettings: $showSettings)
                case .chargers: ChargersView()
                case .trips: TripsView()
                case .charges: ChargesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                ForEach(AppTab.allCases, id: \.rawValue) { tab in
                    Button {
                        model.tab = tab
                    } label: {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(model.tab == tab ? Color.white : Palette.muted)
                            .frame(width: 48, height: 48)
                            .background(model.tab == tab ? Palette.ink : Color.clear, in: Circle())
                    }
                    .accessibilityLabel(tab.label)
                }
            }
            .padding(6)
            .background(Palette.card, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            .padding(.bottom, 8)
        }
        .foregroundStyle(Palette.ink)
        .sheet(isPresented: $showSettings, onDismiss: {
            // Reload however the sheet closed (Done or swipe down).
            Task { await model.load() }
        }) { SettingsView() }
        .sheet(isPresented: $model.showSignIn) {
            NavigationStack {
                SignInView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.showSignIn = false } }
                    }
            }
        }
        .task { await model.load() }
    }
}

struct Card<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SignInView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var pin = ""
    @State private var problem: String?
    @State private var working = false

    var body: some View {
        Form {
            Section("Server") {
                TextField("https://c10.example.com", text: $server)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                TextField("Email", text: $username)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
            } header: {
                Text("Leapmotor account")
            } footer: {
                Text("Used once to sign in. Your password isn't saved on this phone or the server.")
            }
            Section {
                SecureField("Car PIN", text: $pin)
                    .keyboardType(.numberPad)
            } footer: {
                Text("Needed to lock, unlock and control the car. Kept in this phone's Keychain and sent only with a command.")
            }
            Section {
                Button {
                    Task {
                        working = true
                        problem = await model.signIn(server: server, username: username, password: password, pin: pin)
                        working = false
                        if problem == nil {
                            password = ""
                            dismiss()
                        }
                    }
                } label: {
                    HStack {
                        Text("Sign in")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working || server.isEmpty || username.isEmpty || password.isEmpty)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Sign in")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if server.isEmpty { server = model.serverURL }
            if pin.isEmpty { pin = model.pin }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if model.isSignedIn {
                    Section {
                        LabeledContent("Server", value: URL(string: model.serverURL)?.host ?? model.serverURL)
                        SecureField("Car PIN", text: $model.pin)
                            .keyboardType(.numberPad)
                        Button("Sign out", role: .destructive) { Task { await model.signOut() } }
                    } header: {
                        Text("Your car")
                    } footer: {
                        Text("The PIN is kept in this phone's Keychain and sent only with a command.")
                    }
                } else {
                    Section {
                        NavigationLink("Sign in with Leapmotor") { SignInView() }
                    } header: {
                        Text("Your car")
                    } footer: {
                        Text(model.isDemo ? "Not signed in. The app is showing demo data." : "Not signed in.")
                    }
                    Section {
                        DisclosureGroup("Use the Python server") {
                            TextField("http://192.168.1.20:8787", text: $model.serverURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("API key", text: $model.apiToken)
                        }
                    }
                }
                Section {
                    ColorPicker("Accent colour", selection: Binding(
                        get: { model.accent },
                        set: { model.accentHex = $0.hexString }
                    ), supportsOpacity: false)
                    Button("Reset to red") { model.accentHex = Palette.defaultAccentHex }
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Used only for charge and active states.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
