import SwiftUI
import AppKit

extension View {
    /// Frosted card used for every panel.
    func glass(_ radius: CGFloat = 16, fill: Double = 0.08, stroke: Double = 0.12) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(fill)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(stroke), lineWidth: 1))
    }
}

struct ModuleBackground: View {
    let module: Module

    var body: some View {
        ZStack {
            ForEach([module]) { m in
                ZStack {
                    LinearGradient(colors: m.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [m.accent.opacity(0.32), .clear], center: UnitPoint(x: 0.82, y: 0.18), startRadius: 0, endRadius: 640)
                    RadialGradient(colors: [Color.black.opacity(0.4), .clear], center: UnitPoint(x: 0.05, y: 1.0), startRadius: 0, endRadius: 760)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: module)
    }
}

/// The big glowing glass orb with the tool's symbol.
struct HeroIcon: View {
    let module: Module
    var size: CGFloat = 220
    var spinning = false
    @State private var angle: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(module.accent.opacity(0.45))
                .frame(width: size, height: size)
                .blur(radius: size * 0.3)
            Circle()
                .fill(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2))
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.3), radius: 30, y: 18)
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.22), .clear], center: UnitPoint(x: 0.3, y: 0.25), startRadius: 0, endRadius: size * 0.5))
                .frame(width: size, height: size)
            Image(systemName: module.icon)
                .font(.system(size: size * 0.38, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .shadow(color: module.accent.opacity(0.9), radius: 20)
            if spinning {
                Circle()
                    .trim(from: 0, to: 0.32)
                    .stroke(AngularGradient(colors: [.white.opacity(0), .white], center: .center, startAngle: .degrees(0), endAngle: .degrees(115)),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: size + 36, height: size + 36)
                    .rotationEffect(.degrees(angle))
            }
        }
        .onAppear {
            if spinning {
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { angle = 360 }
            }
        }
    }
}

/// The round glass call-to-action button with a pulsing halo.
struct ScanButton: View {
    let title: String
    var diameter: CGFloat = 108
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(hover && enabled ? 0.35 : 0.16), lineWidth: 1)
                    .frame(width: diameter + 22, height: diameter + 22)
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().fill(Color.white.opacity(hover ? 0.24 : 0.12)))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.3), radius: 22, y: 12)
                Text(title)
                    .font(.system(size: max(14, diameter * 0.17), weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .scaleEffect(hover && enabled ? 1.05 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { h in withAnimation(.spring(response: 0.3)) { hover = h } }
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
            .padding(.horizontal, compact ? 11 : 16)
            .padding(.vertical, compact ? 4 : 7)
            .foregroundStyle(prominent ? Color.black.opacity(0.8) : .white)
            .background(Capsule().fill(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.white.opacity(configuration.isPressed ? 0.26 : 0.14))))
            .overlay(Capsule().strokeBorder(Color.white.opacity(prominent ? 0 : 0.2)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

struct FeatureRow: View {
    let feature: Feature

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: feature.icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.white.opacity(0.14)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.2)))
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.system(size: 14, weight: .semibold))
                Text(feature.detail).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65))
            }
        }
    }
}

/// The start screen of every tool: copy on the left, orb on the right, scan button below.
struct ModuleHero<Extra: View>: View {
    let module: Module
    var buttonTitle = "Scan"
    let action: () -> Void
    let extra: () -> Extra

    init(module: Module, buttonTitle: String = "Scan", action: @escaping () -> Void, @ViewBuilder extra: @escaping () -> Extra) {
        self.module = module
        self.buttonTitle = buttonTitle
        self.action = action
        self.extra = extra
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            HStack(alignment: .center, spacing: 70) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(module.title).font(.system(size: 40, weight: .bold, design: .rounded))
                    Text(module.tagline)
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 400, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(module.features) { FeatureRow(feature: $0) }
                    }
                    .padding(.top, 16)
                    extra().padding(.top, 10)
                }
                HeroIcon(module: module, size: 230)
            }
            .padding(.horizontal, 48)
            Spacer(minLength: 24)
            ScanButton(title: buttonTitle, action: action).padding(.bottom, 46)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ModuleHero where Extra == EmptyView {
    init(module: Module, buttonTitle: String = "Scan", action: @escaping () -> Void) {
        self.init(module: module, buttonTitle: buttonTitle, action: action, extra: { EmptyView() })
    }
}

struct ScanStep: Identifiable {
    let id: String
    let icon: String
    let title: String
    var done: Bool = false
}

struct ScanningScreen: View {
    let module: Module
    var title = "Scanning…"
    var status: String
    var steps: [ScanStep] = []
    var onStop: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            HeroIcon(module: module, size: 200, spinning: true)
            Text(title).font(.system(size: 28, weight: .bold, design: .rounded)).padding(.top, 26)
            Text(status.isEmpty ? " " : status)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 560)
            if !steps.isEmpty {
                HStack(spacing: 10) {
                    ForEach(steps) { step in
                        HStack(spacing: 8) {
                            if step.done {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
                            } else {
                                ProgressView().controlSize(.small).tint(.white)
                            }
                            Text(step.title).font(.system(size: 13, weight: .medium))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glass(20, fill: step.done ? 0.16 : 0.07)
                    }
                }
                .padding(.top, 8)
                .animation(.spring(response: 0.4), value: steps.map(\.done))
            }
            Spacer()
            if let onStop {
                Button("Stop", action: onStop).buttonStyle(PillButtonStyle()).padding(.bottom, 46)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DoneScreen: View {
    let module: Module
    let headline: String
    let detail: String
    var failures: [String] = []
    var showEmptyTrash = false
    var buttonTitle = "Done"
    let onDone: () -> Void
    @State private var showFailures = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack(alignment: .bottomTrailing) {
                HeroIcon(module: module, size: 190)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 50))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color(hex: 0x2BD67B))
                    .shadow(color: .black.opacity(0.3), radius: 10)
                    .offset(x: -4, y: -4)
            }
            Text(headline).font(.system(size: 34, weight: .bold, design: .rounded)).padding(.top, 18)
            Text(detail)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)
            HStack(spacing: 10) {
                if showEmptyTrash { EmptyTrashButton() }
                if !failures.isEmpty {
                    Button("\(failures.count) couldn't be removed") { showFailures = true }
                        .buttonStyle(PillButtonStyle())
                        .popover(isPresented: $showFailures) { FailureList(failures: failures) }
                }
            }
            .padding(.top, 6)
            Spacer()
            ScanButton(title: buttonTitle, diameter: 92, action: onDone).padding(.bottom, 42)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FailureList: View {
    let failures: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(failures.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 12)).textSelection(.enabled)
                }
                if !Permissions.hasFullDiskAccess {
                    Button("Grant Full Disk Access…") { Permissions.openFullDiskAccessSettings() }.padding(.top, 6)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 440, height: 260)
    }
}

struct EmptyTrashButton: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @State private var confirm = false
    @State private var working = false
    @State private var freed: Int64?
    @State private var failure: String?

    private var label: String {
        if let failure { return failure }
        guard let freed else { return "Empty Trash" }
        return freed > 0 ? "Freed \(freed.bytes)" : "Trash emptied"
    }

    var body: some View {
        Button {
            confirm = true
        } label: {
            HStack(spacing: 6) {
                if working { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: failure == nil ? "trash" : "exclamationmark.triangle") }
                Text(label).lineLimit(1)
            }
        }
        .buttonStyle(PillButtonStyle())
        .help(failure ?? "")
        .disabled(working || (freed != nil && failure == nil))
        .alert("Empty the Trash?", isPresented: $confirm) {
            Button("Empty Trash", role: .destructive) {
                Task {
                    working = true
                    let r = await offMain { Remover.emptyTrash() }
                    working = false
                    freed = r.freed
                    failure = r.failures.isEmpty ? nil
                        : r.failures.count == 1 ? r.failures[0] : "\(r.failures.count) items couldn't be deleted"
                    monitor.refreshTrash()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything in the Trash will be deleted permanently. This can't be undone.")
        }
    }
}

struct CheckCircle: View {
    let state: CheckState
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Circle().fill(state == .off ? Color.clear : Color.white)
                Circle().strokeBorder(Color.white.opacity(state == .off ? 0.55 : 0), lineWidth: 1.5)
                if state == .on {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.black.opacity(0.75))
                } else if state == .mixed {
                    Capsule().fill(Color.black.opacity(0.75)).frame(width: 8, height: 2.2)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct FileIcon: View {
    let url: URL
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

struct FileRow: View {
    @Binding var item: FileItem
    var showPath = false
    var datePrefix: String? = nil
    var badge: String? = nil
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            CheckCircle(state: item.selected ? .on : .off) { item.selected.toggle() }
            FileIcon(url: item.url)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if let badge {
                        Text(badge).font(.system(size: 9.5, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.18)))
                    }
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if hover {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                } label: {
                    Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
            }
            Text(item.size.bytes)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { item.selected.toggle() }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let d = item.detail { parts.append(d) }
        if showPath { parts.append(item.url.deletingLastPathComponent().tildePath) }
        if let prefix = datePrefix, let date = item.date { parts.append("\(prefix) \(date.relative)") }
        return parts.joined(separator: " · ")
    }
}

struct ResultsHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 28, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.68)).lineLimit(2)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 32)
        .padding(.top, 54)
        .padding(.bottom, 18)
    }
}

/// The bottom bar of a results screen: what's selected, plus the round action button.
struct ActionFooter: View {
    let info: String
    let buttonTitle: String
    var enabled = true
    var note: String? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 26) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(info).font(.system(size: 15, weight: .semibold, design: .rounded))
                if let note { Text(note).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)) }
            }
            .frame(width: 280, alignment: .trailing)
            ScanButton(title: buttonTitle, diameter: 84, enabled: enabled, action: action)
            Color.clear.frame(width: 280, height: 1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36)).foregroundStyle(.white.opacity(0.6))
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SidebarListRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let trailing: String
    let active: Bool
    var check: CheckState? = nil
    var onCheck: (() -> Void)? = nil
    var tint: Color = .white

    var body: some View {
        HStack(spacing: 12) {
            if let check, let onCheck { CheckCircle(state: check, toggle: onCheck) }
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.22)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(trailing).font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .padding(12)
        .glass(14, fill: active ? 0.17 : 0.06, stroke: active ? 0.3 : 0.1)
        .contentShape(Rectangle())
    }
}
