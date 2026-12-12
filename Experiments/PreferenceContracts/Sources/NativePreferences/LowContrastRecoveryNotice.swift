import SwiftUI

/// Describes one measured contrast pair and the scopes that supply its colors.
struct AppearanceContrastFinding: Equatable, Identifiable {
    let field: String
    let ratio: Double
    let foregroundSource: String
    let backgroundSource: String

    var id: String {
        field
    }

    var title: String {
        field == "link" ? "Link" : "Text"
    }

    var summary: String {
        "\(title) contrast: \(ratio.formatted(.number.precision(.fractionLength(1)))):1. "
            + "\(title) color: \(foregroundSource). Background color: \(backgroundSource)."
    }

    var accessibilityLabel: String {
        summary
    }
}

/// Shows which color scopes contribute to low contrast and how selective recovery works.
struct LowContrastRecoveryNotice: View {
    let findings: [AppearanceContrastFinding]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(findings) { finding in
                Text(finding.summary)
                    .accessibilityLabel(finding.accessibilityLabel)
                    .accessibilityIdentifier("low-contrast-finding-\(finding.field)")
            }

            Text(
                "\"All websites\" applies across sites. \"This website\" applies to its pages. "
                    + "\"This page\" applies only here. A theme applies wherever it is selected."
            )
            .accessibilityIdentifier("recovery-scope-explanation")

            Text(
                "In Edit settings, choose a listed source and use that color's Use Default control to remove "
                    + "only that field at that scope. The preview then uses the next matching value, which may "
                    + "still have low contrast. Save or discard pending edits before changing scopes; the editor "
                    + "retargets them."
            )
            .accessibilityIdentifier("recovery-instructions")
        }
        .font(.caption)
        .accessibilityElement(children: .contain)
    }
}

#Preview("Low contrast recovery") {
    LowContrastRecoveryNotice(findings: [
        AppearanceContrastFinding(
            field: "text",
            ratio: 3.8,
            foregroundSource: "This page · /docs",
            backgroundSource: "All websites"
        ),
        AppearanceContrastFinding(
            field: "link",
            ratio: 4.2,
            foregroundSource: "This website · example.com",
            backgroundSource: "All websites"
        ),
    ])
    .padding()
    .frame(width: 380)
    // Prefire renders this view directly, so set the color environment it reads.
    .environment(\.colorScheme, .dark)
}
