import AppKit
import RecodenCore
import SwiftUI

struct Card: ViewModifier {
    var isSelected = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .background(Theme.surface, in: shape)
            .overlay(shape.strokeBorder(isSelected ? Theme.brand : Theme.border, lineWidth: isSelected ? 1.5 : 0.5))
    }
}

extension View {
    func card(selected: Bool = false) -> some View { modifier(Card(isSelected: selected)) }
    /// The defaults of every window: colors that do not follow a system accent, which could be red.
    func prismatic() -> some View { tint(Theme.brand).foregroundStyle(Theme.ink).environment(\.locale, L10n.shared.locale) }
    func fieldBox(focused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return textFieldStyle(.plain).padding(.horizontal, 9).frame(minHeight: 28)
            .background(Theme.raised, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.brand : Theme.border, lineWidth: focused ? 1.5 : 0.5))
    }
    @ViewBuilder func symbolBounce(_ value: some Equatable) -> some View { symbolEffect(.bounce, value: value) }
}

struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBrand)
            .padding(.horizontal, 14).frame(height: 28)
            .background(Theme.brand.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct QuietButtonStyle: ButtonStyle {
    var color = Theme.ink
    var fill = Theme.raised
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        configuration.label.font(.system(size: 13)).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 28)
            .background(fill, in: shape)
            .overlay(shape.fill(Theme.ink.opacity(configuration.isPressed ? 0.1 : isHovering ? 0.05 : 0)))
            .overlay(shape.strokeBorder(Theme.border, lineWidth: 0.5))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

/// A round button with a symbol only. Its title is the tooltip and what VoiceOver reads.
struct IconButton: View {
    let title: String
    let symbol: String
    var isOn = false
    var size: CGFloat = 28
    var color = Theme.secondary
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium))
                .foregroundStyle(isOn ? Theme.brand : color)
                .frame(width: size, height: size)
                .background(isOn ? Theme.brand.opacity(0.14) : Theme.ink.opacity(isHovering ? 0.07 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A switch in the app's own color, whatever accent the system has.
struct PrismToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(Theme.spring) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 10) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? Theme.brand : Theme.off).frame(width: 34, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 1, y: 0.5).padding(2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct PrismCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                CheckMark(isOn: configuration.isOn)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct CheckMark: View {
    let isOn: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape.fill(isOn ? Theme.brand : Theme.raised).frame(width: 15, height: 15)
            .overlay(shape.strokeBorder(isOn ? .clear : Theme.secondary.opacity(0.6), lineWidth: 1))
            .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.onBrand) } }
    }
}

/// A choice between a few options, all visible.
struct Segments<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let isSelected = value == selection
                Button { withAnimation(Theme.spring) { selection = value } } label: {
                    Text(title(value)).font(.system(size: 12, weight: isSelected ? .medium : .regular)).lineLimit(1)
                        .foregroundStyle(isSelected ? Theme.ink : Theme.secondary)
                        .padding(.horizontal, 11).frame(height: 24)
                        .background { if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface).shadow(color: .black.opacity(0.1), radius: 1.5, y: 0.5) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
        .fixedSize()
    }
}

struct Pill: View {
    let text: String
    var symbol: String?
    var color = Theme.secondary
    var wash: Color?
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) }
            Text(text).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 7).frame(height: 18)
        .background(wash ?? color.opacity(0.12), in: Capsule())
    }
}

/// A slim bar. While the end is unknown a light travels along it.
struct ProgressBar: View {
    let fraction: Double
    var color = Theme.active
    var isIndeterminate = false
    var height: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.raised)
                if isIndeterminate, !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        Capsule().fill(LinearGradient(colors: [color.opacity(0.1), color, color.opacity(0.1)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * 0.35)
                            .offset(x: proxy.size.width * (phase * 1.35 - 0.35))
                    }
                } else {
                    Capsule().fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: fraction > 0 ? max(height, proxy.size.width * min(1, fraction)) : 0)
                        .animation(.easeOut(duration: 0.6), value: fraction)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Format.percent(fraction))
    }
}

/// A number field that keeps its value in range when editing ends.
struct NumberField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 64
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
            .focused($isFocused)
            .fieldBox(focused: isFocused).frame(width: width)
            .accessibilityLabel(title)
            .onAppear { text = "\(value)" }
            .onChange(of: value) { if !isFocused || Int(text) != value { text = "\(value)" } }
            .onSubmit(commit)
            .onChange(of: isFocused) { if !isFocused { commit() } }
            .onDisappear(perform: commit)
    }

    private func commit() {
        guard !text.isEmpty else { return }
        if let number = Int(text.trimmingCharacters(in: .whitespaces)) { value = min(max(number, range.lowerBound), range.upperBound) }
        text = "\(value)"
    }
}

struct StepperField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var body: some View {
        HStack(spacing: 6) {
            NumberField(title: title, value: $value, range: range, width: 52)
            Stepper(title, value: $value, in: range).labelsHidden()
        }
    }
}

struct FolderField: View {
    let path: String
    let choose: (String) -> Void
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(Theme.brand)
                Text(path.abbreviatedPath).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .fieldBox()
            .help(path.abbreviatedPath)
            Button("…") { if let folder = Panels.folder(startingAt: path) { choose(folder) } }.buttonStyle(QuietButtonStyle()).accessibilityLabel(tr("common.chooseFolder"))
        }
    }
}

struct TextInput: View {
    let title: String
    @Binding var text: String
    var isSecure = false
    var prompt = ""
    @FocusState private var isFocused: Bool
    var body: some View {
        Group {
            if isSecure { SecureField(title, text: $text, prompt: Text(prompt).foregroundStyle(Theme.secondary)) } else { TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(Theme.secondary)) }
        }
        .labelsHidden().focused($isFocused).fieldBox(focused: isFocused).accessibilityLabel(title)
    }
}

@MainActor
enum Panels {
    static func folder(startingAt path: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(filePath: path.expandedPath)
        return panel.runModal() == .OK ? panel.url?.path(percentEncoded: false).abbreviatedPath : nil
    }

    static func files(extensions: Set<String> = [], folders: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = folders
        panel.allowedContentTypes = extensions.compactMap { .init(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func file(extensions: Set<String> = [], in folder: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { .init(filenameExtension: $0) }
        panel.directoryURL = folder
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(_ data: Data, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        if panel.runModal() == .OK, let url = panel.url { try? data.write(to: url, options: .atomic) }
    }
}


/// A menu that shows the current choice. The system's own takes its arrow color from the accent, which could be red.
struct Choice<Value: Hashable>: View {
    let label: String
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var width: CGFloat?

    var body: some View {
        Menu {
            ForEach(values, id: \.self) { value in
                Button { selection = value } label: { if value == selection { Label(title(value), systemImage: "checkmark") } else { Text(title(value)) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(title(selection)).lineLimit(1).foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 28).frame(width: width)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(label).accessibilityValue(title(selection))
    }
}

struct Badge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(color)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [color.opacity(0.2), color.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            .overlay(Circle().strokeBorder(color.opacity(0.22), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// A warning with room for a way out.
struct Notice<Actions: View>: View {
    let text: String
    var symbol = "exclamationmark.triangle"
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(Theme.amberInk)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.amberInk).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.amberWash, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous).strokeBorder(Theme.amber.opacity(0.3), lineWidth: 0.5))
    }
}
extension Notice where Actions == EmptyView { init(text: String, symbol: String = "exclamationmark.triangle") { self.init(text: text, symbol: symbol) { EmptyView() } } }

/// Frosted, or plain if the user asked for less transparency here or in System Settings.
struct Glass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var system
    @Environment(\.reducesTransparency) private var own
    func body(content: Content) -> some View { if system || own { content.background(Theme.surface, ignoresSafeAreaEdges: []) } else { content.background(.regularMaterial, ignoresSafeAreaEdges: []) } }
}
extension EnvironmentValues { @Entry var reducesTransparency = false }
extension View { func glass() -> some View { modifier(Glass()) } }

/// The mark: light enters a prism of two overlapping diamonds and leaves as a wave of colors.
struct PrismMark: View {
    var isLit = false
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 100
            context.translateBy(x: (size.width - 100 * unit) / 2, y: (size.height - 100 * unit) / 2)
            context.scaleBy(x: unit, y: unit)
            func diamond(_ x: CGFloat, _ half: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: -half, y: -half, width: half * 2, height: half * 2), cornerRadius: half * 0.34, style: .continuous).applying(CGAffineTransform(translationX: x, y: 50).rotated(by: .pi / 4))
            }
            var beam = Path(); beam.move(to: CGPoint(x: 0, y: 50)); beam.addLine(to: CGPoint(x: 30, y: 50))
            context.stroke(beam, with: .linearGradient(Gradient(colors: [Theme.brand.opacity(0), Theme.brand]), startPoint: CGPoint(x: 0, y: 50), endPoint: CGPoint(x: 30, y: 50)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            for (index, color) in [Theme.image, Theme.brand, Theme.active, Theme.success].enumerated() {
                let offset = (CGFloat(index) - 1.5) * 9
                var ray = Path(); ray.move(to: CGPoint(x: 66, y: 50 + offset * 0.35))
                ray.addCurve(to: CGPoint(x: 100, y: 50 + offset * 1.7), control1: CGPoint(x: 78, y: 50 + offset * 0.2 - 7), control2: CGPoint(x: 88, y: 50 + offset * 1.7 + 7))
                context.stroke(ray, with: .linearGradient(Gradient(colors: [color, color.opacity(isLit ? 0.9 : 0.25)]), startPoint: CGPoint(x: 66, y: 50), endPoint: CGPoint(x: 100, y: 50)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            }
            for (x, colors) in [(42.0, [Theme.brand.opacity(0.85), Theme.image.opacity(0.55)]), (58.0, [Theme.active.opacity(0.8), Theme.success.opacity(0.45)])] {
                let path = diamond(x, 19)
                context.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: x - 20, y: 28), endPoint: CGPoint(x: x + 20, y: 72)))
                context.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 0.8)
            }
        }
        .accessibilityHidden(true)
    }
}
