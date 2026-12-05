import SwiftUI

// Shared anatomy of the Cartographie native direction (DESIGN/02-composants.md).
// Screens compose these pieces instead of re-deriving paddings, radii and tones.

/// Semantic tone of a status. A status always pairs a symbol, a text and a color.
enum DrivyTone {
    case neutral, accent, success, warning, danger

    var foreground: Color {
        switch self {
        case .neutral: DrivyTheme.muted
        case .accent: DrivyTheme.accent
        case .success: DrivyTheme.success
        case .warning: DrivyTheme.warning
        case .danger: DrivyTheme.danger
        }
    }

    /// The tone drawn as a shape (glyph, ring, badge, pin, marker); `foreground` stays the ink of words.
    var signal: Color {
        switch self {
        case .neutral, .accent: foreground
        case .success: DrivyTheme.successSignal
        case .warning: DrivyTheme.warningSignal
        case .danger: DrivyTheme.dangerSignal
        }
    }

    var background: Color {
        switch self {
        case .neutral: DrivyTheme.surfaceMuted
        case .accent: DrivyTheme.accentSoft
        case .success: DrivyTheme.successSurface
        case .warning: DrivyTheme.warningSurface
        case .danger: DrivyTheme.dangerSurface
        }
    }

    /// The tone a status, a note or a message is drawn in. Drivy reads in blue, grey and white: an ordinary
    /// state (done, accepted) and a point to check are said by their words, in neutral ink. Only what is
    /// critical keeps a colour of its own. Orange and green stay available for the few places where the
    /// colour itself is the information: the observation scale, a GPS alert while driving.
    var quiet: DrivyTone {
        switch self {
        case .success, .warning: .neutral
        case .neutral, .accent, .danger: self
        }
    }
}

/// A status said in words: « En pause », « Archivé », « À vérifier ». Secondary typography, no pill, no
/// fill and no symbol: it sits on the line of what it qualifies and never competes with it. `symbol` is
/// kept for callers and no longer drawn; `tone` only matters when it is critical (danger) or an action
/// in the accent. On one line it keeps its natural width so neighbours compress first; at accessibility
/// text sizes it wraps.
struct DrivyStatusBadge: View {
    let title: String
    var symbol: String? = nil
    var tone: DrivyTone = .neutral
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let wraps = typeSize.isAccessibilitySize
        Text(title)
            .font(.subheadline)
            .foregroundStyle(tone.quiet.foreground)
            .lineLimit(wraps ? nil : 1)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: !wraps, vertical: true)
    }
}

/// Small live-state line with a dot, as on the session card (« GPS actif »).
/// The dot scales with the caption text so it stays proportionate.
struct DrivyStatusDot: View {
    let title: String
    var tone: DrivyTone = .neutral
    @ScaledMetric(relativeTo: .caption) private var dotSize: CGFloat = 6

    init(title: String, tone: DrivyTone = .neutral) {
        self.title = title
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: DrivySpacing.xs) {
            Circle().fill(tone.signal).frame(width: dotSize, height: dotSize).accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone.foreground)
        .accessibilityElement(children: .combine)
    }
}

/// Section title with an optional trailing text action (« Ensuite · Tout voir »).
/// At accessibility text sizes the action moves under the title. The action's
/// whole 44 pt frame is tappable, not only its glyphs.
struct DrivySectionHeader: View {
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DrivySpacing.xs))
        layout {
            Text(title)
                .font(.drivySection)
                .foregroundStyle(DrivyTheme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !stacked { Spacer(minLength: 0) }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.drivyText)
            }
        }
    }
}

/// Initials in a neutral circle, or the person's own photo when the school has one for them.
/// Never a placeholder picture or a fake logo.
/// The circle keeps its size; very large text sizes shrink the initials to fit.
/// Selected, the circle takes the surface so it stays visible on the soft-accent
/// row that carries the selection.
struct DrivyAvatar: View {
    /// A person at the head of a page: the learner's dossier, the account of the Profile tab.
    static let pageSize: CGFloat = 52

    let name: String
    var size: CGFloat = 44
    var isSelected = false
    /// JPEG bytes read from the school (`GET /v1/people/{id}/photo`). Undecodable bytes fall back to initials.
    var photo: Data? = nil

    var body: some View {
        if let photo, let image = UIImage(data: photo) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay { if isSelected { Circle().strokeBorder(DrivyTheme.accent, lineWidth: 2) } }
                .accessibilityHidden(true)
        } else {
            Text(DrivyAvatar.initials(name))
                .font(size > 52 ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(DrivySpacing.xxs)
                .foregroundStyle(isSelected ? DrivyTheme.accent : DrivyTheme.text)
                .frame(width: size, height: size)
                .background(isSelected ? DrivyTheme.surfaceRaised : DrivyTheme.surfaceMuted, in: Circle())
                .accessibilityHidden(true)
        }
    }

    static func initials(_ name: String) -> String {
        let parts = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).prefix(2)
        let letters = parts.compactMap { $0.first.map { String($0).uppercased() } }.joined()
        return letters.isEmpty ? "?" : letters
    }
}

/// Where a shared row sits. On a reading page (`page`) rows breathe: headline, 64 pt, Drivy pressed highlight.
/// Inside a native grouped List or Form (`grouped`, set by `drivyFormRows()`) they follow the Settings rhythm of
/// the NavigationLinks next to them: body text, 44 pt, the system cell highlight and the system chevron.
enum DrivyRowContext { case page, grouped }

extension EnvironmentValues {
    @Entry var drivyRowContext: DrivyRowContext = .page
}

/// Navigation row used for settings, school actions and dossier sections:
/// leading symbol, title, optional detail, chevron. Full-width hit area.
/// At accessibility text sizes the badge moves under the text and the symbol
/// aligns to the first line, so nothing is truncated or pushed off screen.
/// VoiceOver reads one element: title, detail, badge, as a button.
struct DrivyNavigationRow: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var badge: DrivyStatusBadge? = nil
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.drivyRowContext) private var context
    @ScaledMetric(relativeTo: .title3) private var symbolWidth: CGFloat = 28

    init(
        title: String,
        detail: String? = nil,
        symbol: String? = nil,
        badge: DrivyStatusBadge? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.badge = badge
        self.action = action
    }

    var body: some View {
        if context == .grouped {
            // The automatic style gives the native full-cell highlight; every color below is explicit.
            Button(action: action) { label }
        } else {
            Button(action: action) { label }
                .buttonStyle(DrivyRowButtonStyle())
        }
    }

    private var label: some View {
        let stacked = typeSize.isAccessibilitySize
        let grouped = context == .grouped
        return HStack(alignment: stacked ? .firstTextBaseline : .center, spacing: grouped ? DrivySpacing.s : DrivySpacing.m) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.title3.weight(.medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(DrivyTheme.muted)
                    .frame(width: symbolWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                Text(title).font(grouped ? .body : .headline).foregroundStyle(DrivyTheme.text)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(DrivyTheme.muted)
                }
                if stacked, let badge { badge.padding(.top, DrivySpacing.xxs) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DrivySpacing.xs)
            if !stacked, let badge { badge }
            DrivyRowChevron()
        }
        .padding(.vertical, grouped ? DrivySpacing.xs : DrivySpacing.m)
        .frame(maxWidth: .infinity, minHeight: grouped ? DrivyLayout.tapTarget : 64, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The chevron that says « opens »: Drivy's on a reading page, the system's own inside a grouped list,
/// so it never differs from a NavigationLink in the same section.
struct DrivyRowChevron: View {
    @Environment(\.drivyRowContext) private var context

    var body: some View {
        Image(systemName: "chevron.forward")
            .font(context == .grouped ? .footnote.weight(.semibold) : .caption.weight(.semibold))
            .foregroundStyle(context == .grouped ? DrivyTheme.listChevron : DrivyTheme.textTertiary)
            .accessibilityHidden(true)
    }
}

/// Rows highlight while pressed without drawing a card around every item. A disabled row takes the disabled ink
/// (`disabledText`), never an opacity; a row has no shape of its own, so no `disabledSurface` is drawn. Labels that
/// set their own ink read `isEnabled` (see `DrivyLessonRow`).
struct DrivyRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        // Active, la ligne garde l’encre de son libellé ; désactivée, l’encre par défaut passe à `disabledText`.
        Group {
            if isEnabled { configuration.label } else { configuration.label.foregroundStyle(DrivyTheme.disabledText) }
        }
            .background {
                RoundedRectangle(cornerRadius: DrivyRadius.field, style: .continuous)
                    .fill(DrivyTheme.surfaceMuted)
                    .padding(.horizontal, -DrivySpacing.xs)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
            .animation(DrivyMotion.feedback(reduceMotion), value: configuration.isPressed)
            .animation(DrivyMotion.feedback(reduceMotion), value: isEnabled)
    }
}

/// A list of rows separated by hairlines, under an optional section header.
struct DrivyRowGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                DrivySectionHeader(title: title).padding(.bottom, DrivySpacing.xxs)
            }
            Group(subviews: content) { rows in
                let lastID = rows.last?.id
                ForEach(rows) { row in
                    row
                    if row.id != lastID { Divider().overlay(DrivyTheme.border) }
                }
            }
        }
    }
}

/// Start/end time column for lesson rows (tabular, aligned).
struct DrivyTimeColumn: View {
    let start: String
    let end: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
            Text(start).font(.headline.monospacedDigit()).foregroundStyle(DrivyTheme.text)
            if let end {
                Text(end).font(.caption.monospacedDigit()).foregroundStyle(DrivyTheme.muted)
            }
        }
        .frame(minWidth: 52, alignment: .leading)
    }
}

/// Empty state that always proposes one clear next action when one exists.
/// Use inside a section; a whole empty screen keeps ContentUnavailableView.
/// At accessibility text sizes the symbol sits above the text.
struct DrivyEmptyState: View {
    let title: String
    var message: String = ""
    var symbol: String = "tray"
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    /// An empty section stays compact; full-screen absence uses ContentUnavailableView.
    private var isAlone: Bool { message.isEmpty && (actionTitle == nil || action == nil) }

    var body: some View {
        if isAlone && !typeSize.isAccessibilitySize {
            VStack(spacing: DrivySpacing.s) {
                Image(systemName: symbol)
                    .font(.title2)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(DrivyTheme.muted)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(DrivyTheme.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .center)
            .padding(.vertical, DrivySpacing.m)
            .accessibilityElement(children: .combine)
        } else {
            standardBody
        }
    }

    @ViewBuilder private var standardBody: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DrivySpacing.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DrivySpacing.m))
        layout {
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(DrivyTheme.muted)
                .frame(minWidth: 32, alignment: stacked ? .leading : .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DrivySpacing.xs) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(DrivyTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !message.isEmpty {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(DrivyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.drivyText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DrivySpacing.s)
        .accessibilityElement(children: .contain)
    }
}

/// Elevated card used for the one dominant decision of a screen
/// (next session, current lesson). Hairline border, no decorative shadow.
/// Corners are concentric: card radius = inner content radius + padding.
struct DrivyCard<Content: View>: View {
    var padding: CGFloat = DrivySpacing.m
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(DrivyGroupedSurface(cornerRadius: DrivyRadius.content + padding))
    }
}

/// Shared surface of DrivyCard and DrivyPanel: canvas fill and hairline.
/// Increase Contrast swaps the faint hairline for the control border so the
/// block edge stays visible on a white page.
struct DrivyGroupedSurface: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let increased = contrast == .increased
        return content
            .background(DrivyTheme.surfaceCard, in: shape)
            .overlay {
                shape.strokeBorder(increased ? DrivyTheme.controlBorder : DrivyTheme.border,
                                   lineWidth: increased ? 1 : 0.5)
            }
    }
}

/// Screen header shown under the navigation bar: context line (school) and date.
struct DrivyContextHeader: View {
    let context: String?
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
            if let context, !context.isEmpty {
                Text(context).font(.subheadline.weight(.semibold)).foregroundStyle(DrivyTheme.muted)
            }
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(DrivyTheme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Floating control over the map: Liquid Glass is reserved for chrome on top
    /// of the map (tokens materialPolicy), never for reading surfaces.
    func drivyMapControl<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular.interactive(), in: shape)
    }
}

extension String {
    /// « lundi 21 septembre » → « Lundi 21 septembre », without title-casing every word.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Transparent « La trace » symbol. The Home Screen uses its own full-bleed icon.
struct DrivyBrandMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            Image("DrivyBrandTrace")
                .resizable()
                .scaledToFit()
                .mask(alignment: .top) {
                    Rectangle().scaleEffect(y: appeared || reduceMotion ? 1 : 0, anchor: .top)
                }
                .animation(DrivyMotion.trace(reduceMotion), value: appeared)
            Image("DrivyBrandMarker")
                .resizable()
                .scaledToFit()
                .scaleEffect(appeared || reduceMotion ? 1 : 0.9)
                .opacity(appeared || reduceMotion ? 1 : 0)
                .animation(DrivyMotion.settle(reduceMotion)?.delay(0.35), value: appeared)
        }
        .opacity(reduceMotion && !appeared ? 0 : 1)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : nil, value: appeared)
        .onAppear { appeared = true }
        .accessibilityHidden(true)
    }
}

/// Schematic route line from the mockups: a stepped path with start and end
/// dots. Illustrative only, never a recorded position. Hidden from VoiceOver.
struct DrivyRouteGlyph: View {
    var lineWidth: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let points = [
                CGPoint(x: w * 0.06, y: h * 0.86),
                CGPoint(x: w * 0.06, y: h * 0.62),
                CGPoint(x: w * 0.46, y: h * 0.62),
                CGPoint(x: w * 0.46, y: h * 0.18),
                CGPoint(x: w * 0.94, y: h * 0.18),
            ]
            var path = Path()
            path.addLines(points)
            let dotRadius = lineWidth + 2
            context.stroke(path, with: .color(DrivyTheme.routeHalo), style: StrokeStyle(lineWidth: lineWidth + 4, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(DrivyTheme.route), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            for point in [points[0], points[points.count - 1]] {
                let dot = Path(ellipseIn: CGRect(x: point.x - dotRadius, y: point.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                context.fill(dot, with: .color(DrivyTheme.routeHalo))
                context.stroke(dot, with: .color(DrivyTheme.route), lineWidth: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Inline feedback next to where the action happened (success, warning, error).
/// Symbol + text + tone, never color alone.
struct DrivyInlineMessage: View {
    let text: String
    var tone: DrivyTone = .success

    private var symbol: String {
        switch tone {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        case .accent, .neutral: "info.circle.fill"
        }
    }

    var body: some View {
        // The symbol keeps saying what kind of message this is; the colour is kept for what is critical.
        let ink = tone.quiet
        return Label {
            Text(text).foregroundStyle(ink == .neutral ? DrivyTheme.text : ink.foreground)
        } icon: {
            Image(systemName: symbol).foregroundStyle(ink.foreground)
        }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .padding(DrivySpacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ink.background, in: RoundedRectangle(cornerRadius: DrivyRadius.field, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

/// The single selection pattern of the app: a card that fills with the soft
/// accent and gains an accent border when selected, with press feedback.
/// Pair it with a trailing DrivySelectionMark so selection never relies on
/// color alone; VoiceOver hears the Selected trait from the style itself.
struct DrivySelectionCardStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: DrivyRadius.content, style: .continuous)
        let idleBorder = contrast == .increased ? DrivyTheme.controlBorder : DrivyTheme.border
        return configuration.label
            .padding(DrivySpacing.m)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .background(isSelected ? DrivyTheme.accentSoft : DrivyTheme.surfaceCard, in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? DrivyTheme.accent : idleBorder,
                                   lineWidth: isSelected ? 1.5 : (contrast == .increased ? 1 : 0.5))
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? DrivyPress.scale : 1)
            .animation(DrivyMotion.press(reduceMotion), value: configuration.isPressed)
            .animation(DrivyMotion.feedback(reduceMotion), value: isSelected)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Trailing selection mark shared by every selection card.
struct DrivySelectionMark: View {
    let isSelected: Bool
    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? DrivyTheme.accent : DrivyTheme.controlBorder)
            .accessibilityHidden(true)
    }
}

/// Retry action inside error notices: outlined in the danger tone, 44 pt.
struct DrivyRetryButton: View {
    var title = "Réessayer"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, DrivySpacing.s)
                .frame(minHeight: DrivyLayout.tapTarget)
                .overlay {
                    RoundedRectangle(cornerRadius: DrivyRadius.field, style: .continuous)
                        .strokeBorder(DrivyTheme.danger, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: DrivyRadius.field, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(DrivyTheme.danger)
    }
}

/// Label and value read together: « Permis · B », « Durée · 1 h 30 ».
/// Side by side at regular text sizes, stacked at accessibility sizes; the
/// value wraps and is never truncated. Set `numeric` for times, prices and
/// counts (tabular digits). VoiceOver reads « label, value » as one element.
struct DrivyKeyValueRow: View {
    let title: String
    let value: String
    var symbol: String? = nil
    var numeric = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DrivySpacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DrivySpacing.m))
        layout {
            Group {
                if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .font(.subheadline)
            .foregroundStyle(DrivyTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: DrivySpacing.xs) }
            Text(value)
                .font(numeric ? Font.body.monospacedDigit() : Font.body)
                .foregroundStyle(DrivyTheme.text)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, DrivySpacing.xs)
        .frame(maxWidth: .infinity, minHeight: DrivyLayout.tapTarget, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// Named loading state: a spinner never stands alone, the text says which
/// operation is running (« Chargement de l’agenda… »). Inline in a section;
/// a full-screen wait keeps a centered ProgressView with the same text.
struct DrivyLoadingState: View {
    let title: String

    var body: some View {
        HStack(spacing: DrivySpacing.s) {
            ProgressView()
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(DrivyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, DrivySpacing.s)
        .frame(maxWidth: .infinity, minHeight: DrivyLayout.tapTarget, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

extension View {
    /// A block of rows laid on the canvas outside a native List (dossier, learner's Progression): the same white
    /// cell, inset and rounding as a grouped section, so both families of pages read as one application.
    func drivyGroupedBlock(verticalPadding: CGFloat = DrivySpacing.xs) -> some View {
        padding(.horizontal, DrivySpacing.m)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DrivyTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: DrivyRadius.groupedBlock, style: .continuous))
    }

    /// Shape of a menu's label, for the tap and for the system's own animation. When a menu closes, iOS
    /// settles back onto the label's shape: left rectangular around a round bubble, a square flashes around it.
    func drivyMenuLabelShape(_ shape: some Shape) -> some View {
        contentShape([.interaction, .contextMenuPreview, .hoverEffect], shape)
    }

    /// Content column of a page built from grouped blocks: the side margin of a native grouped list, so its
    /// blocks line up with the sections of Profile.
    func drivyGroupedPageContent(maxWidth: CGFloat = DrivyLayout.formColumn) -> some View {
        padding(.horizontal, DrivySpacing.m)
            .padding(.vertical, DrivySpacing.m)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// Content column of every reading page: page margins (wider on regular
    /// width), readable width, centered on iPad.
    func drivyPageContent(maxWidth: CGFloat = DrivyLayout.readingColumn) -> some View {
        modifier(DrivyPageContent(maxWidth: maxWidth))
    }
}

private struct DrivyPageContent: ViewModifier {
    let maxWidth: CGFloat
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, DrivySpacing.page(sizeClass))
            .padding(.vertical, DrivySpacing.m)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

/// Content that unfolds in place (« Informations personnelles » of a learner's dossier): the label, then a chevron
/// pointing down that turns as it opens, the same glyph as a competency row of Progression. A forward chevron
/// means « opens elsewhere »; this one never looks like it. Under Reduce Motion the symbol swaps instead of turning
/// and the content fades in.
struct DrivyDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DrivyMotion.reveal(reduceMotion)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(alignment: .center, spacing: DrivySpacing.s) {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: reduceMotion && configuration.isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DrivyTheme.muted)
                        .rotationEffect(.degrees(!reduceMotion && configuration.isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: DrivyLayout.tapTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Déplié" : "Replié")
            if configuration.isExpanded {
                configuration.content
                    .transition(.opacity)
            }
        }
    }
}

extension DisclosureGroupStyle where Self == DrivyDisclosureStyle {
    /// `.disclosureGroupStyle(.drivy)`: see DrivyDisclosureStyle.
    static var drivy: DrivyDisclosureStyle { DrivyDisclosureStyle() }
}
