import SwiftUI
import UIKit
import QuartzCore

final class FrameClock: NSObject, ObservableObject {
    @Published var delta: Double = 0
    @Published var fps: Double = 0
    private var link: CADisplayLink?
    private var previous: CFTimeInterval?
    private var frameCount = 0
    private var interval = 0.0

    func start() {
        guard link == nil else { return }
        let display = CADisplayLink(target: self, selector: #selector(frame(_:)))
        let maximum = Float(UIScreen.main.maximumFramesPerSecond)
        display.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, maximum), maximum: maximum, preferred: maximum)
        display.add(to: .main, forMode: .common)
        link = display
    }
    @objc private func frame(_ display: CADisplayLink) {
        defer { previous = display.timestamp }
        guard let last = previous else { return }
        let dt = display.timestamp - last
        guard dt > 0 else { return }
        frameCount += 1
        interval += dt
        if interval >= 0.5 {
            fps = Double(frameCount) / interval
            frameCount = 0
            interval = 0
        }
        delta = dt
    }
    func stop() {
        link?.invalidate()
        link = nil
        previous = nil
        frameCount = 0
        interval = 0
        delta = 0
        fps = 0
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
struct LabView: View {
    @State private var model = VehicleModel()
    @StateObject private var clock = FrameClock()
    @Environment(\.scenePhase) private var phase
    @State private var shareURL: URL?
    @State private var error: String?
    @State private var showingShare = false

    let violet = Color(red: 0.65, green: 0.43, blue: 1)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VEHICLE LAB").font(.caption.bold()).tracking(3).foregroundStyle(violet)
                        Text("Стенд автомобиля").font(.title2.bold())
                    }
                    Spacer()
                    Text("\(Int(clock.fps.rounded())) FPS").font(.system(.caption, design: .monospaced)).padding(10).background(.thinMaterial, in: Capsule())
                }
                VStack(spacing: 12) {
                    Text(String(format: "%.0f", model.speedKmh)).font(.system(size: 66, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("км/ч").font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: min(1, model.speedKmh / max(1, model.tuning.topSpeed))).tint(violet)
                    HStack { Text(String(format: "%.0f м", model.distance)); Spacer(); Text(String(format: "%.1f с", model.elapsed)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(20).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 28))
                HStack {
                    Text("Пресет").font(.headline)
                    Spacer()
                    Picker("Пресет", selection: Binding(get: {model.preset}, set: {model.choosePreset($0)})) {
                        ForEach(["2101","2104","2106","2107"], id: \.self) { Text("ВАЗ-" + $0).tag($0) }
                    }.disabled(model.recording).tint(violet)
                }
                VStack(spacing: 14) {
                    tuningRow("Ограничитель скорости", unit: "км/ч", value: $model.tuning.topSpeed, range: 40...260, step: 5)
                    tuningRow("Ускорение", unit: "м/с²", value: $model.tuning.acceleration, range: 1...15, step: 0.5)
                    tuningRow("Торможение", unit: "м/с²", value: $model.tuning.braking, range: 2...20, step: 0.5)
                }.padding(16).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                HStack(spacing: 10) {
                    pedalButton("Газ", symbol: "arrow.up", pedal: .throttle)
                    pedalButton("Нейтраль", symbol: "minus", pedal: .coast)
                    pedalButton("Тормоз", symbol: "octagon", pedal: .brake)
                }
                HStack {
                    Button { if model.recording { model.stopRecording() } else { model.startRecording() } } label: {
                        Label(model.recording ? "Остановить" : "REC", systemImage: model.recording ? "stop.circle.fill" : "record.circle")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(model.recording ? .red : violet)
                    Button { export() } label: { Label("JSON", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).disabled(model.samples.isEmpty || model.recording)
                    Button { model.resetMotion() } label: { Image(systemName: "arrow.counterclockwise").padding(4) }.buttonStyle(.bordered).accessibilityLabel("Сброс")
                }
                Text("\(model.samples.count) измерений · локальная модель, без подключения к играм")
                    .font(.footnote).foregroundStyle(.secondary)
                if let error = error { Text(error).font(.footnote).foregroundStyle(.red) }
            }.padding(20).frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
        .background(LinearGradient(colors: [Color(red: 0.14, green: 0.07, blue: 0.25), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
        .preferredColorScheme(.dark)
        .onAppear { if phase == .active { clock.start() } }
        .onDisappear { model.pedal = .coast; clock.stop() }
        .onChange(of: phase) { value in
            if value == .active { clock.start() }
            else { model.pedal = .coast; model.stopRecording(); clock.stop() }
        }
        .onReceive(clock.$delta) { dt in model.step(dt) }
        .sheet(isPresented: $showingShare) {
            if let url = shareURL { ShareSheet(file: url) }
        }
    }
    func tuningRow(_ title: String, unit: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title).font(.subheadline.weight(.medium)); Spacer(); Text(String(format: "%.1f %@", value.wrappedValue, unit)).font(.caption.monospacedDigit()).foregroundStyle(violet) }
            Slider(value: value, in: range, step: step).tint(violet).accessibilityLabel(title)
        }
    }
    func pedalButton(_ title: String, symbol: String, pedal: Pedal) -> some View {
        Button { model.pedal = pedal } label: {
            VStack(spacing: 6) { Image(systemName: symbol).font(.title3); Text(title).font(.caption.bold()) }.frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(model.pedal == pedal ? violet.opacity(0.65) : Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain)
        .accessibilityAddTraits(model.pedal == pedal ? .isSelected : [])
    }
    func export() {
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("vehicle-lab-" + UUID().uuidString + ".json")
            try model.exportJSON().write(to: url, options: .atomic)
            shareURL = url
            showingShare = true
            error = nil
        } catch { self.error = "Не удалось создать отчёт: " + error.localizedDescription }
    }
}
@main struct VehicleLabApp: App {
    var body: some Scene { WindowGroup { LabView() } }
}
