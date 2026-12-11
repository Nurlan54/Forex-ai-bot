import SwiftUI
import Charts

struct PricePoint: Identifiable {
    let id = UUID()
    let index: Int
    let close: Double
}

struct CandleResponse: Decodable {
    let values: [Candle]
    let status: String?
}
struct Candle: Decodable {
    let datetime: String
    let close: String
}
struct APIError: Decodable {
    let message: String?
    let code: Int?
}

@main
struct AIForexTraderApp: App {
    var body: some Scene {
        WindowGroup { DashboardView().preferredColorScheme(.dark) }
    }
}

@MainActor
final class ForexViewModel: ObservableObject {
    @Published var symbol = "EUR/USD"
    @Published var interval = "15min"
    @Published var closes: [Double] = []
    @Published var latestPrice: Double?
    @Published var rsi: Double?
    @Published var ema12: Double?
    @Published var ema26: Double?
    @Published var macd: Double?
    @Published var signal: String = "VERİ BEKLENİYOR"
    @Published var signalReason: String = "Fiyat verisi yüklenince kurallı değerlendirme yapılır."
    @Published var status = "API anahtarı girip Yenile'ye dokunun."
    @Published var isLoading = false
    @Published var apiKey = UserDefaults.standard.string(forKey: "twelvedata_key") ?? ""

    var chartPoints: [PricePoint] {
        // API newest-first; chart is displayed oldest-first.
        Array(closes.reversed().enumerated()).map { PricePoint(index: $0.offset, close: $0.element) }
    }

    var symbols = ["EUR/USD", "GBP/USD", "USD/JPY", "XAU/USD"]

    func saveKey() {
        UserDefaults.standard.set(apiKey, forKey: "twelvedata_key")
        status = "Anahtar cihazda kaydedildi. Yenile'ye dokunun."
    }

    func load() async {
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            status = "Twelve Data API anahtarı gerekli."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            var components = URLComponents(string: "https://api.twelvedata.com/time_series")!
            components.queryItems = [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "interval", value: interval),
                URLQueryItem(name: "outputsize", value: "100"),
                URLQueryItem(name: "apikey", value: apiKey)
            ]
            let (data, response) = try await URLSession.shared.data(from: components.url!)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                status = "Sunucu yanıtı alınamadı. API anahtarını/limitini kontrol edin."
                return
            }
            if let error = try? JSONDecoder().decode(APIError.self, from: data),
               let message = error.message {
                status = "API: \(message)"
                return
            }
            let payload = try JSONDecoder().decode(CandleResponse.self, from: data)
            let values = payload.values.compactMap { Double($0.close) }
            guard values.count >= 30 else {
                status = "Yeterli fiyat verisi dönmedi."
                return
            }
            closes = values
            latestPrice = values.first
            rsi = calculateRSI(Array(values.reversed()), period: 14)
            let chronological = Array(values.reversed())
            ema12 = ema(chronological, period: 12).last
            ema26 = ema(chronological, period: 26).last
            if let e12 = ema12, let e26 = ema26 { macd = e12 - e26 }
            evaluateRuleSignal()
            status = "Veri güncellendi • \(payload.values.first?.datetime ?? "")"
        } catch {
            status = "Veri alınamadı: \(error.localizedDescription)"
        }
    }


    private func evaluateRuleSignal() {
        guard let rsi, let ema12, let ema26, let macd else {
            signal = "VERİ YETERSİZ"
            signalReason = "Göstergeler hesaplanamadı."
            return
        }
        // Conservative illustrative rules, not a predictive AI model.
        if rsi < 30 && ema12 > ema26 && macd > 0 {
            signal = "AL (KURAL)"
            signalReason = "RSI düşük bölgede; EMA12 > EMA26 ve MACD pozitif. Yine de doğrulama/backtest gerekir."
        } else if rsi > 70 && ema12 < ema26 && macd < 0 {
            signal = "SAT (KURAL)"
            signalReason = "RSI yüksek bölgede; EMA12 < EMA26 ve MACD negatif. Yine de doğrulama/backtest gerekir."
        } else {
            signal = "BEKLE"
            signalReason = "AL/SAT koşulları aynı anda oluşmadı; işlem açmamak daha temkinli."
        }
    }

    private func ema(_ data: [Double], period: Int) -> [Double] {
        guard !data.isEmpty else { return [] }
        let alpha = 2.0 / (Double(period) + 1.0)
        var result = [data[0]]
        for value in data.dropFirst() {
            result.append(alpha * value + (1 - alpha) * result.last!)
        }
        return result
    }

    private func calculateRSI(_ chronological: [Double], period: Int) -> Double? {
        guard chronological.count > period else { return nil }
        let changes = zip(chronological.dropFirst(), chronological).map { $0 - $1 }
        let recent = changes.suffix(period)
        let gains = recent.filter { $0 > 0 }.reduce(0, +) / Double(period)
        let losses = recent.filter { $0 < 0 }.map(abs).reduce(0, +) / Double(period)
        if losses == 0 { return 100 }
        let rs = gains / losses
        return 100 - (100 / (1 + rs))
    }
}

struct DashboardView: View {
    @StateObject private var vm = ForexViewModel()
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.04, blue: 0.055).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    marketSelector
                    chartCard
                    indicatorCard
                    signalCard
                    statusCard
                    Text("Bilgi amaçlı analiz prototipidir; yatırım tavsiyesi veya kârlılık garantisi değildir. API verisi gecikmeli olabilir. Otomatik emir göndermez.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(14).background(.orange.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Twelve Data API") {
                        SecureField("API anahtarı", text: $vm.apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Anahtarı cihazda kaydet") { vm.saveKey() }
                    }
                    Section {
                        Text("API anahtarı bu prototipte cihazın UserDefaults alanında tutulur; üretim uygulamasında Keychain ve tercihen sunucu proxy'si kullanılmalıdır.")
                            .font(.footnote)
                    }
                }
                .navigationTitle("Ayarlar")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Kapat") { showSettings = false } } }
            }
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "brain.head.profile").font(.system(size: 32)).foregroundStyle(.cyan)
            VStack(alignment: .leading) {
                Text("AI Forex Trader").font(.title2.bold())
                Text("Canlı veri • Teknik göstergeler").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showSettings = true } label: { Image(systemName: "gearshape").font(.title2) }
        }
    }

    private var marketSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Parite", selection: $vm.symbol) {
                ForEach(vm.symbols, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Periyot", selection: $vm.interval) {
                Text("1 dk").tag("1min")
                Text("5 dk").tag("5min")
                Text("15 dk").tag("15min")
                Text("1 saat").tag("1h")
                Text("4 saat").tag("4h")
            }
            .pickerStyle(.menu)
            HStack {
                VStack(alignment: .leading) {
                    Text("Son fiyat").font(.caption).foregroundStyle(.secondary)
                    Text(vm.latestPrice.map { $0.formatted(.number.precision(.fractionLength(3...5))) } ?? "—")
                        .font(.largeTitle.bold().monospacedDigit())
                }
                Spacer()
                Button {
                    Task { await vm.load() }
                } label: {
                    Label(vm.isLoading ? "Yükleniyor" : "Yenile", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Color.cyan.opacity(0.18)).clipShape(Capsule())
                }
                .disabled(vm.isLoading)
            }
        }
        .padding(16).background(Color.white.opacity(0.045)).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fiyat grafiği").font(.headline)
            if vm.chartPoints.count > 1 {
                Chart(vm.chartPoints) { p in
                    LineMark(x: .value("Bar", p.index), y: .value("Close", p.close))
                        .foregroundStyle(.cyan).interpolationMethod(.catmullRom)
                    AreaMark(x: .value("Bar", p.index), y: .value("Close", p.close))
                        .foregroundStyle(.cyan.opacity(0.10))
                }.frame(height: 200)
            } else {
                ContentUnavailableView("Henüz veri yok", systemImage: "chart.xyaxis.line",
                                      description: Text("API anahtarını girip fiyatları yükleyin."))
                    .frame(height: 180)
            }
        }
        .padding(16).background(Color.white.opacity(0.045)).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var indicatorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Teknik göstergeler").font(.headline)
            metric("RSI (14)", vm.rsi.map { String(format: "%.2f", $0) } ?? "—")
            metric("EMA (12)", vm.ema12.map { String(format: "%.5f", $0) } ?? "—")
            metric("EMA (26)", vm.ema26.map { String(format: "%.5f", $0) } ?? "—")
            metric("MACD (EMA12−EMA26)", vm.macd.map { String(format: "%.5f", $0) } ?? "—")
        }
        .padding(16).background(Color.white.opacity(0.045)).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func metric(_ name: String, _ value: String) -> some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit().bold() }
    }

    private var signalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Sinyal değerlendirmesi", systemImage: "sparkles").font(.headline)
            HStack {
                Text(vm.signal).font(.title3.bold())
                    .foregroundStyle(vm.signal.hasPrefix("AL") ? .green : (vm.signal.hasPrefix("SAT") ? .red : .orange))
                Spacer()
                Text("KURAL MOTORU").font(.caption2.bold()).foregroundStyle(.secondary)
            }
            Text(vm.signalReason).font(.subheadline).foregroundStyle(.secondary)
            Text("Bu, AI/ML tahmini değildir; basit ve açıklanabilir indikatör eşiklerine dayalı örnek sinyaldir.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cyan.opacity(0.07))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.cyan.opacity(0.3)))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var statusCard: some View {
        Text(vm.status).font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}
