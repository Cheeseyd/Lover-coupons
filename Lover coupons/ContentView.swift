import SwiftUI
import PassKit
import VisionKit
import Vision

struct ContentView: View {
    var body: some View {
        TabView {
            CreateCouponView().tabItem { Label("Create", systemImage: "heart.fill") }
            RedeemView().tabItem { Label("Redeem", systemImage: "qrcode.viewfinder") }
            SettingsView().tabItem { Label("Settings", systemImage: "gear") }
        }.tint(.pink)
    }
}
enum API {
    static let base = URL(string: "https://love-coupon-server.onrender.com")!
    static func request(_ url: URL, method: String = "GET") async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "LoveCoupons", code: 1, userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "Request failed"])
        }
        return data
    }
}
struct CreateCouponView: View {
    @AppStorage("senderName") private var senderName = ""
    @State private var coupon = ""
    @State private var pass: PKPass?
    @State private var shareURL: URL?
    @State private var showing = false
    @State private var busy = false
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Image(systemName: "heart.fill").font(.system(size: 48)).foregroundStyle(.pink); Spacer() }
                }.listRowBackground(Color.clear)
                Section("Your coupon") {
                    TextField("A movie night together", text: $coupon, axis: .vertical)
                    TextField("From", text: $senderName)
                }
                Button(busy ? "Creating…" : "Create coupon") { Task { await create() } }
                    .disabled(busy || coupon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || senderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let shareURL {
                    Section("Created coupon") {
                        Button("Add to Apple Wallet") {
                            if PKAddPassesViewController.canAddPasses() { showing = true }
                            else { message = "Wallet unavailable." }
                        }
                        ShareLink(item: shareURL) { Label("Share coupon / AirDrop", systemImage: "square.and.arrow.up") }
                    }
                }
                if !message.isEmpty { Text(message) }
            }.navigationTitle("Love Coupons")
            .sheet(isPresented: $showing) { if let pass { PassView(pass: pass) } }
        }
    }
    private func create() async {
        busy = true; message = ""; shareURL = nil; pass = nil; defer { busy = false }
        do {
            var url = URLComponents(url: API.base.appendingPathComponent("coupon"), resolvingAgainstBaseURL: false)!
            url.queryItems = [.init(name: "text", value: coupon), .init(name: "from", value: senderName)]
            let data = try await API.request(url.url!)
            pass = try PKPass(data: data)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("LoveCoupon.pkpass")
            try data.write(to: file, options: .atomic)
            shareURL = file
        } catch { message = error.localizedDescription }
    }
}
struct PassView: UIViewControllerRepresentable {
    let pass: PKPass
    func makeUIViewController(context: Context) -> UIViewController {
        if let controller = PKAddPassesViewController(pass: pass) { return controller }
        return UIViewController()
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
struct SettingsView: View {
    @AppStorage("senderName") private var senderName = ""
    var body: some View { NavigationStack { Form { TextField("Your name", text: $senderName) }.navigationTitle("Settings") } }
}
struct RedeemView: View {
    @State private var scanning = false
    @State private var pending = ""
    @State private var confirming = false
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Image(systemName: "qrcode.viewfinder").font(.system(size: 64)).foregroundStyle(.pink); Spacer() }
                    Button("Scan coupon") {
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable { scanning = true }
                        else { message = "Camera scanner unavailable. Enter the coupon code manually." }
                    }
                    TextField("Coupon URL or ID", text: $pending).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Redeem coupon") { confirming = true }.disabled(pending.isEmpty)
                }
                if !message.isEmpty { Text(message) }
            }.navigationTitle("Redeem")
            .sheet(isPresented: $scanning) {
                ScannerView { code in pending = code; scanning = false }
            }
            .confirmationDialog("Redeem this coupon?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Redeem") { Task { await redeem() } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
    private func redeem() async {
        let code = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        let id: String
        if let url = URL(string: code), url.scheme == "https", url.host == API.base.host, url.pathComponents.count == 3, url.pathComponents[1] == "redeem" { id = url.lastPathComponent }
        else if code.lowercased().hasPrefix("coupon:") { id = String(code.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines) }
        else { id = code }
        guard UUID(uuidString: id) != nil else { message = "Invalid coupon code."; return }
        do {
            let data = try await API.request(API.base.appendingPathComponent("redeem").appendingPathComponent(id), method: "GET")
            message = String(data: data, encoding: .utf8) ?? "Coupon redeemed."
        } catch { message = error.localizedDescription }
    }
}
struct ScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) { controller.stopScanning() }
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case .barcode(let barcode) = item, let code = barcode.payloadStringValue { dataScanner.stopScanning(); onCode(code) }
        }
    }
}
