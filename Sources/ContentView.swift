import SwiftUI
import UIKit

struct ContentView: View {
    @State private var count = 0
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var buildInfo: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                            .font(.system(size: 56))
                            .foregroundStyle(.tint)
                        Text("Hello, iPhone!")
                            .font(.largeTitle.bold())
                        Text("Windows → GitHub Actions → Sideloadly")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                Section("计数器") {
                    HStack {
                        Text("\(count)")
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Spacer()
                        Button {
                            count -= 1
                            haptic()
                        } label: {
                            Image(systemName: "minus.circle.fill").font(.title)
                        }
                        Button {
                            count += 1
                            haptic()
                        } label: {
                            Image(systemName: "plus.circle.fill").font(.title)
                        }
                    }
                    .buttonStyle(.borderless)
                }

                Section("设备信息（来自原生 UIKit API）") {
                    LabeledContent("设备", value: UIDevice.current.model)
                    LabeledContent("系统", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    LabeledContent("设备名", value: UIDevice.current.name)
                    LabeledContent("当前时间", value: now.formatted(date: .omitted, time: .standard))
                    LabeledContent("App 版本", value: buildInfo)
                }
            }
            .navigationTitle("HelloiPhone")
            .onReceive(timer) { now = $0 }
        }
    }

    private func haptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

#Preview {
    ContentView()
}
