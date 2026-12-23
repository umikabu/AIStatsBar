import SwiftUI

/// Lightweight identifiable wrapper so raw values (e.g. `Int` or `String`) work in `UniformMenuPicker`.
struct PickerOption<Value: Hashable & Sendable>: Identifiable, Sendable {
    let id: Value
    let value: Value
    let title: String

    init(value: Value, title: String) {
        self.id = value
        self.value = value
        self.title = title
    }
}

/// Fixed-width borderless macOS dropdown menu button that prevents AppKit `Picker` intrinsic-width centering.
struct UniformMenuPicker<SelectionValue: Hashable, Option: Identifiable>: View {
    @Binding var selection: SelectionValue
    let options: [Option]
    let width: CGFloat
    let fallbackTitle: String?
    let optionValue: (Option) -> SelectionValue
    let optionTitle: (Option) -> String

    init(
        selection: Binding<SelectionValue>,
        options: [Option],
        width: CGFloat = 212,
        fallbackTitle: String? = nil,
        optionValue: @escaping (Option) -> SelectionValue,
        optionTitle: @escaping (Option) -> String
    ) {
        self._selection = selection
        self.options = options
        self.width = width
        self.fallbackTitle = fallbackTitle
        self.optionValue = optionValue
        self.optionTitle = optionTitle
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var currentTitle: String {
        if let selected = options.first(where: { optionValue($0) == selection }) {
            return optionTitle(selected)
        }
        return fallbackTitle ?? (options.first.map(optionTitle) ?? "")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        let fillColor: Color = {
            if colorScheme == .dark {
                return Color.white.opacity(isHovered ? 0.13 : 0.085)
            } else {
                return Color.white.opacity(isHovered ? 0.96 : 0.78)
            }
        }()
        let borderColor: Color = {
            if colorScheme == .dark {
                return Color.white.opacity(isHovered ? 0.22 : 0.14)
            } else {
                return Color.black.opacity(isHovered ? 0.16 : 0.11)
            }
        }()

        Menu {
            Picker("", selection: $selection) {
                ForEach(options) { option in
                    Text(optionTitle(option))
                        .tag(optionValue(option))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(currentTitle)
                    .font(DS.Typography.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isHovered ? .primary : .secondary)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 26, alignment: .leading)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
            .shadow(
                color: colorScheme == .light ? Color.black.opacity(0.06) : .clear,
                radius: 1.5,
                y: 0.5
            )
            .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: true)
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

extension UniformMenuPicker where SelectionValue: Sendable, Option == PickerOption<SelectionValue> {
    init(
        selection: Binding<SelectionValue>,
        options: [PickerOption<SelectionValue>],
        width: CGFloat = 212,
        fallbackTitle: String? = nil
    ) {
        self.init(
            selection: selection,
            options: options,
            width: width,
            fallbackTitle: fallbackTitle,
            optionValue: \.value,
            optionTitle: \.title
        )
    }
}
