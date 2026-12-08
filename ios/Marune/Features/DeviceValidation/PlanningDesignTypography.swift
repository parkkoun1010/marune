#if DEBUG && MARUNE_CONTROLLED_VALIDATION
import CoreText
import Foundation
import SwiftUI

enum PlanningDesignTypographyVariant: String, CaseIterable, Identifiable, Sendable {
    case a = "A"
    case b = "B"
    case c = "C"

    var id: String { rawValue }

    var summary: String {
        switch self {
        case .a:
            "MaruBuri display · Pretendard UI"
        case .b:
            "MaruBuri display · SUIT UI"
        case .c:
            "SUIT only"
        }
    }

    var displayLarge: Font {
        displayFont(size: 28, relativeTo: .largeTitle)
    }

    var displayTitle3: Font {
        displayFont(size: 20, relativeTo: .title3)
    }

    var question: Font {
        sansFont(weight: .semibold, size: 22, relativeTo: .title2)
    }

    var dateTimeLarge: Font {
        sansFont(weight: .semibold, size: 28, relativeTo: .largeTitle)
    }

    var uiTitle3: Font {
        sansFont(weight: .semibold, size: 20, relativeTo: .title3)
    }

    var dateHeadline: Font {
        sansFont(weight: .medium, size: 17, relativeTo: .headline)
    }

    var bodyCallout: Font {
        sansFont(weight: .regular, size: 16, relativeTo: .callout)
    }

    var buttonCallout: Font {
        sansFont(weight: .semibold, size: 16, relativeTo: .callout)
    }

    var buttonHeadline: Font {
        sansFont(weight: .semibold, size: 17, relativeTo: .headline)
    }

    var bodySubheadline: Font {
        sansFont(weight: .regular, size: 15, relativeTo: .subheadline)
    }

    var metadataSubheadline: Font {
        sansFont(weight: .medium, size: 15, relativeTo: .subheadline)
    }

    var importantSubheadline: Font {
        sansFont(weight: .semibold, size: 15, relativeTo: .subheadline)
    }

    var buttonSubheadline: Font {
        sansFont(weight: .semibold, size: 15, relativeTo: .subheadline)
    }

    var bodyCaption: Font {
        sansFont(weight: .regular, size: 12, relativeTo: .caption)
    }

    var metadataCaption: Font {
        sansFont(weight: .medium, size: 12, relativeTo: .caption)
    }

    var importantCaption: Font {
        sansFont(weight: .semibold, size: 12, relativeTo: .caption)
    }

    var metadataCaption2: Font {
        sansFont(weight: .medium, size: 11, relativeTo: .caption2)
    }

    var importantCaption2: Font {
        sansFont(weight: .semibold, size: 11, relativeTo: .caption2)
    }

    private func displayFont(size: CGFloat, relativeTo textStyle: Font.TextStyle) -> Font {
        .custom(displayPostScriptName, size: size, relativeTo: textStyle)
    }

    private func sansFont(
        weight: PlanningDesignFontWeight,
        size: CGFloat,
        relativeTo textStyle: Font.TextStyle
    ) -> Font {
        .custom(sansPostScriptName(for: weight), size: size, relativeTo: textStyle)
    }

    private var displayPostScriptName: String {
        switch self {
        case .a, .b:
            "MaruBuriot-SemiBold"
        case .c:
            "SUIT-SemiBold"
        }
    }

    private func sansPostScriptName(for weight: PlanningDesignFontWeight) -> String {
        let family = self == .a ? "Pretendard" : "SUIT"
        return "\(family)-\(weight.postScriptSuffix)"
    }
}

private enum PlanningDesignFontWeight {
    case regular
    case medium
    case semibold

    var postScriptSuffix: String {
        switch self {
        case .regular:
            "Regular"
        case .medium:
            "Medium"
        case .semibold:
            "SemiBold"
        }
    }
}

enum PlanningDesignTypographyRegistrar {
    private struct FontResource: Sendable {
        let subdirectory: String
        let filename: String
    }

    private static let resources = [
        FontResource(subdirectory: "MaruBuri", filename: "MaruBuri-Regular"),
        FontResource(subdirectory: "MaruBuri", filename: "MaruBuri-SemiBold"),
        FontResource(subdirectory: "Pretendard", filename: "Pretendard-Regular"),
        FontResource(subdirectory: "Pretendard", filename: "Pretendard-Medium"),
        FontResource(subdirectory: "Pretendard", filename: "Pretendard-SemiBold"),
        FontResource(subdirectory: "SUIT", filename: "SUIT-Regular"),
        FontResource(subdirectory: "SUIT", filename: "SUIT-Medium"),
        FontResource(subdirectory: "SUIT", filename: "SUIT-SemiBold")
    ]

    private static let registration: Void = {
        for resource in resources {
            let subdirectory = "MaruneValidationResources/Fonts/\(resource.subdirectory)"
            guard let url = Bundle.main.url(
                forResource: resource.filename,
                withExtension: "otf",
                subdirectory: subdirectory
            ) else {
                preconditionFailure("Missing validation font: \(subdirectory)/\(resource.filename).otf")
            }

            var registrationError: Unmanaged<CFError>?
            guard CTFontManagerRegisterFontsForURL(url as CFURL, .process, &registrationError) else {
                let error = registrationError?.takeRetainedValue()
                // The app registers the same MaruBuri and SUIT files at launch
                // (MaruneFontRegistrar), so a name that is already registered is usable here.
                let code = error.map(CFErrorGetCode)
                if code == CTFontManagerError.alreadyRegistered.rawValue
                    || code == CTFontManagerError.duplicatedName.rawValue {
                    continue
                }
                let details = error.map { String(describing: $0) } ?? "unknown CoreText error"
                preconditionFailure("Could not register \(resource.filename): \(details)")
            }
        }
    }()

    static func register() {
        _ = registration
    }
}
#endif
