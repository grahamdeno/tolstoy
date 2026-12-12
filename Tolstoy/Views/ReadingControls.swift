import SwiftUI

/// Text size, line spacing, and theme. Size and spacing sit on top of the system text size.
struct ReadingControls: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var sampleSize: CGFloat = 20

    var body: some View {
        @Bindable var settings = settings
        let theme = settings.resolvedTheme(for: colorScheme)

        NavigationStack {
            Form {
                Section {
                    Text("The lamp was lit, and the shelves went on.")
                        .font(.system(size: sampleSize * settings.readerTextSize.multiplier, design: .serif))
                        .lineSpacing(sampleSize * settings.readerTextSize.multiplier * settings.readerLeading.fraction)
                        .foregroundStyle(theme.ink.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(theme.paper.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel("Sample of the reading theme")
                }

                Section {
                    Picker("Text size", selection: $settings.readerTextSize) {
                        ForEach(ReaderTextSize.allCases) { size in
                            Text(size.label).tag(size)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Text size")
                } footer: {
                    Text("This adjusts the size on top of your iPhone's text size.")
                }

                Section {
                    Picker("Line spacing", selection: $settings.readerLeading) {
                        ForEach(ReaderLeading.allCases) { leading in
                            Text(leading.label).tag(leading)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Line spacing")
                }

                Section {
                    Picker("Theme", selection: $settings.readerTheme) {
                        Text("Match appearance").tag(ReaderTheme?.none)
                        ForEach(ReaderTheme.allCases) { item in
                            Text(item.label).tag(ReaderTheme?.some(item))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Theme")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SheetGround())
            .navigationTitle("Reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
