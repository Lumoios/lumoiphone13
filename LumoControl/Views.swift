import SwiftUI

private let accent = Color(red: 0.44, green: 0.67, blue: 1.0)

struct GlassSurface: ViewModifier {
    var radius: CGFloat = 26
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius))
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius))
                .overlay {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.10), lineWidth: 0.8)
                }
        }
    }
}

extension View {
    func glassSurface(radius: CGFloat = 26) -> some View { modifier(GlassSurface(radius: radius)) }
}

struct ScreenBackground: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            RadialGradient(colors: [accent.opacity(0.24), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color.indigo.opacity(0.14), .clear], center: .bottomLeading, startRadius: 0, endRadius: 380)
        }.ignoresSafeArea()
    }
}

struct RootView: View {
    @EnvironmentObject private var model: ControlModel
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TabView {
            NavigationStack { DashboardView() }
                .tabItem { Label("Обзор", systemImage: "square.grid.2x2") }
            NavigationStack { ServicesView() }
                .tabItem { Label("Сервисы", systemImage: "server.rack") }
            NavigationStack { EventsView() }
                .tabItem { Label("События", systemImage: "waveform.path.ecg") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .tint(accent)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.refresh()
            while !Task.isCancelled {
                let seconds = model.autoRefresh ? model.refreshSeconds : 3
                do { try await Task.sleep(for: .seconds(seconds)) }
                catch { break }
                if model.autoRefresh && !Task.isCancelled { await model.refresh() }
            }
        }
    }
}

struct DashboardView: View {
    @EnvironmentObject private var model: ControlModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var main: ServiceStatus { model.services[0] }
    private var headline: String {
        switch main.state {
        case .reachable: return "Сайт доступен"
        case .warning: return "Нужна проверка"
        case .unavailable: return "Нет ответа"
        case .waiting: return "Проверка связи"
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(LinearGradient(colors: [.blue, .indigo, .black], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 18))
                        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.3)) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Lumo Control").font(.title2.bold())
                        Text("Инфраструктура").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .semibold)).padding(15)
                            .glassSurface(radius: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.refreshing)
                    .accessibilityLabel("Обновить статус")
                }
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Label("Внешний доступ", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Circle().fill(main.state.color).frame(width: 10, height: 10)
                            .shadow(color: main.state.color.opacity(0.5), radius: 8)
                    }
                    Text(headline).font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .spring(response: 0.42), value: headline)
                    Text(main.detail).font(.subheadline).foregroundStyle(.secondary)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(main.latency.map { "\($0) мс" } ?? "—")
                                .font(.system(.title2, design: .monospaced, weight: .semibold))
                                .contentTransition(.numericText())
                            Text("Время запроса").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.refreshing { ProgressView() }
                        else if let date = model.lastRefresh {
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(date, style: .time).font(.subheadline.monospacedDigit())
                                Text("Последняя проверка").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(22).glassSurface(radius: 30)
                HStack {
                    Text("Ресурсы сервера").font(.headline)
                    Spacer()
                    Image(systemName: "cpu").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 9)], spacing: 9) {
                    MetricTile(name: "CPU", value: model.metric?.cpu, color: .cyan)
                    MetricTile(name: "RAM", value: model.metric?.ram, color: .indigo)
                    MetricTile(name: "Диск", value: model.metric?.disk, color: .mint)
                }
                Text(model.monitorDetail).font(.footnote).foregroundStyle(.secondary)
                if let date = model.metricUpdated {
                    Text("Метрики получены: " + date.formatted(date: .omitted, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Состояние сервисов").font(.headline)
                VStack(spacing: 0) {
                    ForEach(model.services) { service in
                        ServiceRow(service: service)
                        if service.id != model.services.last?.id { Divider().padding(.leading, 50) }
                    }
                }.padding(.horizontal, 15).glassSurface()
                if model.metric?.state != nil || model.metric?.gsm != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Lumo Control · ESP32", systemImage: "sensor.tag.radiowaves.forward").font(.headline)
                        if let state = model.metric?.state { LabeledContent("Статус", value: state) }
                        if let gsm = model.metric?.gsm { LabeledContent("GSM", value: gsm) }
                        if let uptime = model.metric?.uptimeSeconds, uptime >= 0, uptime < 1e12 {
                            LabeledContent("Uptime", value: "\(Int(uptime / 60)) мин")
                        }
                    }.padding(18).glassSurface()
                }
                Text("HTTP-проверка подтверждает ответ сайта, но не гарантирует работу базы данных или всех API.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(ScreenBackground())
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
    }
}

struct MetricTile: View {
    let name: String
    let value: Double?
    let color: Color
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var valid: Double? {
        guard let value, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(color.opacity(0.14), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat((valid ?? 0) / 100))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .spring(response: 0.5), value: valid ?? 0)
                Text(valid.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }.frame(width: 68, height: 68)
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }.padding(.vertical, 16).frame(maxWidth: .infinity)
            .glassSurface(radius: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(valid.map { String(format: "%.0f процентов", $0) } ?? "Нет данных")
    }
}

struct ServiceRow: View {
    let service: ServiceStatus
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: service.symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(accent)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(service.name).font(.subheadline.weight(.semibold))
                Text(service.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 3)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(service.state.color).frame(width: 7, height: 7)
                    Text(service.state.title).font(.caption.weight(.medium))
                }.foregroundStyle(service.state.color)
                if let latency = service.latency {
                    Text("\(latency) мс").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 13)
    }
}

struct ServicesView: View {
    @EnvironmentObject private var model: ControlModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(model.services) { service in
                    VStack(alignment: .leading, spacing: 14) {
                        ServiceRow(service: service)
                        Divider()
                        let address = service.id == "main" ? model.mainURL : model.supportURL
                        Text(address).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        if let url = ControlModel.httpsURL(address) {
                            Link(destination: url) {
                                Label("Открыть в браузере", systemImage: "arrow.up.right")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    }.padding(18).glassSurface()
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("API мониторинга", systemImage: "network").font(.headline)
                    Text(model.monitorDetail).foregroundStyle(.secondary)
                    Text(model.monitorURL.isEmpty ? "Настройте HTTPS URL в разделе «Настройки»." : model.monitorURL)
                        .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
                Text("Приложение выполняет только чтение данных. Управление Windows и удалённый рабочий стол остаются в Windows App.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }.background(ScreenBackground()).navigationTitle("Сервисы")
        .refreshable { await model.refresh() }
        .toolbar {
            Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(model.refreshing).accessibilityLabel("Обновить")
        }
    }
}

struct EventsView: View {
    @EnvironmentObject private var model: ControlModel
    @State private var confirmClear = false
    var body: some View {
        Group {
            if model.events.isEmpty {
                ContentUnavailableView("Нет событий", systemImage: "waveform.path.ecg", description: Text("Здесь появятся изменения HTTP-статусов после проверок."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        ForEach(model.events) { e in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: e.severity == "ok" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.title3).foregroundStyle(e.severity == "ok" ? Color.mint : Color.orange)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(e.service).font(.headline)
                                    Text(e.text).font(.subheadline)
                                    Text(e.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.padding(16).glassSurface(radius: 22)
                        }
                    }.padding(18).frame(maxWidth: 720).frame(maxWidth: .infinity)
                }
            }
        }.background(ScreenBackground()).navigationTitle("События")
        .toolbar {
            Button { confirmClear = true } label: { Image(systemName: "trash") }
                .disabled(model.events.isEmpty).accessibilityLabel("Очистить историю")
        }
        .confirmationDialog("Удалить локальную историю?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) { model.clearEvents() }
            Button("Отмена", role: .cancel) {}
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: ControlModel
    @State private var main = ""
    @State private var support = ""
    @State private var monitor = ""
    @State private var token = ""
    @State private var dark = true
    @State private var automatic = true
    @State private var interval = 30
    @State private var initialized = false
    @State private var message = ""
    @State private var showMessage = false

    var body: some View {
        Form {
            Section("Сервисы") {
                VStack(alignment: .leading) {
                    Text("Основной сайт").font(.caption).foregroundStyle(.secondary)
                    TextField("https://mes-lumo.ru/", text: $main).urlInput()
                }
                VStack(alignment: .leading) {
                    Text("Поддержка").font(.caption).foregroundStyle(.secondary)
                    TextField("https://support.mes-lumo.ru/", text: $support).urlInput()
                }
            }
            Section {
                TextField("HTTPS URL API мониторинга", text: $monitor).urlInput()
                SecureField("Токен (необязательно)", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Данные сервера") }
              footer: { Text("Используйте HTTPS-адрес действующего API только для чтения. Токен хранится в Keychain и отправляется только на указанный API. Без API метрики скрыты.") }
            Section("Интерфейс") {
                Toggle("Всегда тёмная тема", isOn: $dark)
                Toggle("Автообновление", isOn: $automatic)
                Picker("Интервал", selection: $interval) {
                    ForEach([15,30,60], id: \.self) { Text("\($0) сек").tag($0) }
                }.disabled(!automatic)
            }
            Section {
                Button {
                    if let error = model.saveSettings(main: main, support: support, monitor: monitor, secret: token,
                                                      dark: dark, automatic: automatic, interval: interval) {
                        message = error
                    } else {
                        message = "Изменения сохранены. Обновите статус в разделе «Обзор»."
                        Task { await model.refresh() }
                    }
                    showMessage = true
                } label: {
                    Label("Сохранить настройки", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }.font(.headline)
            }
            Section("О приложении") {
                LabeledContent("Версия", value: "1.0")
                LabeledContent("Интерфейс", value: interfaceName)
                Text("Проверки выполняются, пока приложение активно. Фоновые уведомления и управление системой в эту версию не включены.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden).background(ScreenBackground())
        .navigationTitle("Настройки")
        .onAppear {
            guard !initialized else { return }
            initialized = true
            main = model.mainURL; support = model.supportURL; monitor = model.monitorURL
            token = model.token; dark = model.darkMode; automatic = model.autoRefresh; interval = model.refreshSeconds
        }
        .alert("Lumo Control", isPresented: $showMessage) { Button("OK", role: .cancel) {} } message: { Text(message) }
    }
    private var interfaceName: String {
        if #available(iOS 26.0, *) { return "Liquid Glass" }
        return "SwiftUI Material"
    }
}

private extension View {
    func urlInput() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
    }
}
