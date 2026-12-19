//
//  JackfieldCatalog.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import BasicCatalog
import BasicCatalogSwiftUI
import SwiftUI

/// Jackfield's own A2UI component catalog: the same 18 component APIs as the Basic Catalog,
/// rendered with Jackfield's Liquid Glass styling — glass buttons and input controls, plain
/// surfaces for dense content, and glass grouped around nearby control rows.
///
/// The catalog registers under its own id alongside the Basic Catalog for every supported
/// protocol version, so a surface can request either one and the Basic Catalog remains the
/// fallback. Surfaces written against the Basic Catalog render with identical behavior under
/// Jackfield styling because both catalogs are built from the same component APIs.
@MainActor
enum JackfieldCatalog {
    // MARK: - Catalog identity

    /// The canonical catalog URI for the specified A2UI protocol version.
    nonisolated static func catalogURI(version: A2UIProtocolVersion) -> String {
        switch version {
        case .v09:
            return "https://joestump-agent.github.io/jackfield/catalogs/v0_9/jackfield/catalog.json"
        case .v091:
            return "https://joestump-agent.github.io/jackfield/catalogs/v0_9_1/jackfield/catalog.json"
        case .v10:
            return "https://joestump-agent.github.io/jackfield/catalogs/v1_0/jackfield/catalog.json"
        }
    }

    /// The catalog id Jackfield surfaces pin to by default: the v1.0 catalog.
    nonisolated static var catalogID: String {
        catalogURI(version: .v10)
    }

    /// The catalogs the renderer tells an agent it supports, for protocol version 1.0: the
    /// Basic Catalog, then Jackfield's own. These are what `A2UISurfaceStore` registers and
    /// what every A2A message advertises in its renderer capabilities.
    nonisolated static let catalogIDs = [
        "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json",
        catalogID,
    ]

    /// The catalogs Jackfield registers with its message processors: the Basic Catalog for
    /// every supported protocol version, with the Jackfield catalog alongside it.
    static var processorCatalogs: [Catalog<ComponentImplementation>] {
        BasicCatalogImplementation.allCatalogs + allCatalogs
    }

    /// All supported Jackfield catalog implementations, one per protocol version.
    static var allCatalogs: [Catalog<ComponentImplementation>] {
        A2UIProtocolVersion.allCases.map { makeCatalog(version: $0) }
    }

    /// Returns a new Jackfield `Catalog<ComponentImplementation>` for the specified A2UI
    /// protocol version whose `formatNumber`, `formatCurrency` and `pluralize` functions use
    /// `locale`, which defaults to `BasicFunctions.defaultLocale` (`en_US`), and whose
    /// `openUrl` function passes the resolved URL to `openURLHandler`.
    static func makeCatalog(
        version: A2UIProtocolVersion,
        locale: Locale = BasicFunctions.defaultLocale,
        openURLHandler: (any OpenURLHandler)? = nil
    ) -> Catalog<ComponentImplementation> {
        switch version {
        case .v09, .v091:
            return Catalog(
                id: catalogURI(version: version),
                protocolVersion: version,
                components: allComponents,
                functions: V09BasicFunctions.makeFunctions(
                    locale: locale, openURLHandler: openURLHandler),
                themeSchema: V09BasicCatalog.themeSchema,
                instructions: instructions
            )
        case .v10:
            return Catalog(
                id: catalogURI(version: .v10),
                protocolVersion: .v10,
                components: v10Components,
                functions: V10BasicFunctions.makeFunctions(
                    locale: locale, openURLHandler: openURLHandler),
                themeSchema: nil,
                instructions: instructions
            )
        }
    }

    /// Markdown design guidelines the catalog ships with, which agents add to their prompt
    /// alongside its components and functions.
    private static let instructions = """
        Jackfield renders this catalog with Liquid Glass styling: Buttons are glass controls, \
        Cards and layout containers sit on plain surfaces, and text fields and choice pickers \
        use glass. Group dense content in Cards and keep headings and streaming text free of \
        glass.
        """

    // MARK: - Components

    /// All 18 concrete component implementations for SwiftUI.
    static let allComponents: [ComponentImplementation] = [
        text, image, icon, video, audioPlayer, row, column, list, card, tabs, modal,
        divider, button, textField, checkBox, choicePicker, slider, dateTimeInput,
    ]

    /// All 18 concrete component implementations configured with v1.0 schemas for SwiftUI.
    static let v10Components: [ComponentImplementation] = {
        let buildersByName = Dictionary(
            uniqueKeysWithValues: allComponents.map { ($0.name, $0.builder) })
        return V10BasicCatalog.components.compactMap { api in
            guard let builder = buildersByName[api.name] else { return nil }
            return ComponentImplementation(api: api, builder: builder)
        }
    }()

    /// A `Text` component on the plain surface, with no glass over streaming or dense text.
    static let text = ComponentImplementation(api: BasicCatalogComponents.text) { node in
        A2UIText(node: node)
    }

    static let image = ComponentImplementation(api: BasicCatalogComponents.image) { node in
        A2UIImage(node: node)
    }

    static let icon = ComponentImplementation(api: BasicCatalogComponents.icon) { node in
        A2UIIcon(node: node)
    }

    static let video = ComponentImplementation(api: BasicCatalogComponents.video) { node in
        A2UIVideo(node: node)
    }

    static let audioPlayer = ComponentImplementation(api: BasicCatalogComponents.audioPlayer) { node in
        A2UIAudioPlayer(node: node)
    }

    /// A `Row` on the plain surface. Rows that spread their children across the full width —
    /// the footer action rows — group their glass controls in a `GlassEffectContainer`, so
    /// nearby buttons morph together.
    static let row = ComponentImplementation(api: BasicCatalogComponents.row) { node in
        Group {
            if Self.isDistributedRow(node) {
                GlassEffectContainer(spacing: 8) {
                    A2UIRow(node: node)
                }
            } else {
                A2UIRow(node: node)
            }
        }
    }

    /// A `Column` on the plain surface.
    static let column = ComponentImplementation(api: BasicCatalogComponents.column) { node in
        A2UIColumn(node: node)
    }

    static let list = ComponentImplementation(api: BasicCatalogComponents.list) { node in
        A2UIList(node: node)
    }

    /// A `Card` on the plain surface: a soft hierarchical fill and no glass, so dense content
    /// stays legible.
    static let card = ComponentImplementation(api: BasicCatalogComponents.card) { node in
        A2UICard(node: node)
            .environment(\.a2uiCardStyle, JackfieldPlainCardStyle())
    }

    /// A `Tabs` component whose tab bar is a row of glass pills.
    static let tabs = ComponentImplementation(api: BasicCatalogComponents.tabs) { node in
        JackfieldTabs(node: node)
    }

    /// A `Modal` whose trigger is typically a glass Button; the sheet itself is system chrome.
    static let modal = ComponentImplementation(api: BasicCatalogComponents.modal) { node in
        A2UIModal(node: node)
    }

    static let divider = ComponentImplementation(api: BasicCatalogComponents.divider) { node in
        A2UIDivider(node: node)
    }

    /// A `Button` in Liquid Glass: standard and primary buttons get glass, borderless stays a
    /// plain text control.
    static let button = ComponentImplementation(api: BasicCatalogComponents.button) { node in
        A2UIButton(node: node)
            .environment(\.a2uiButtonStyle, JackfieldGlassButtonStyle())
    }

    /// A `TextField` whose input control sits in regular Liquid Glass.
    static let textField = ComponentImplementation(api: BasicCatalogComponents.textField) { node in
        A2UITextField(node: node)
            .environment(\.a2uiTextFieldStyle, JackfieldGlassTextFieldStyle())
    }

    static let checkBox = ComponentImplementation(api: BasicCatalogComponents.checkBox) { node in
        A2UICheckBox(node: node)
    }

    static let choicePicker = ComponentImplementation(api: BasicCatalogComponents.choicePicker) { node in
        A2UIChoicePicker(node: node)
    }

    static let slider = ComponentImplementation(api: BasicCatalogComponents.slider) { node in
        A2UISlider(node: node)
    }

    static let dateTimeInput = ComponentImplementation(api: BasicCatalogComponents.dateTimeInput) { node in
        A2UIDateTimeInput(node: node)
    }

    private static func isDistributedRow(_ node: Node) -> Bool {
        switch node.string(for: "justify") {
        case "spaceBetween", "spaceAround", "spaceEvenly":
            return true
        default:
            return false
        }
    }
}

// MARK: - Styles

/// Jackfield's button style: Liquid Glass on standard and primary buttons, a plain text
/// control when borderless, and the standard 44 pt minimum tap target.
struct JackfieldGlassButtonStyle: A2UIButtonStyle {
    @Environment(\.a2uiTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let isBorderless = configuration.variant == .borderless
        configuration.label
            .padding(.horizontal, isBorderless ? 4 : 16)
            .padding(.vertical, isBorderless ? 4 : 10)
            .frame(minHeight: isBorderless ? nil : 44)
            .foregroundStyle(foregroundColor(for: configuration.variant))
            .modifier(
                JackfieldButtonChrome(
                    isBorderless: isBorderless, variant: configuration.variant))
            .opacity(opacity(for: configuration))
    }

    private func opacity(for configuration: Configuration) -> Double {
        if configuration.isDisabled {
            return 0.5
        }
        return configuration.isPressed ? 0.85 : 1.0
    }

    private func foregroundColor(for variant: Configuration.Variant) -> Color {
        switch variant {
        case .primary:
            return .white
        case .borderless:
            return .a2uiPrimary(from: theme)
        case .standard:
            return .primary
        }
    }
}

/// The glass chrome of a Jackfield button: accent-tinted glass for the primary variant,
/// regular interactive glass otherwise, and no chrome at all when borderless.
private struct JackfieldButtonChrome: ViewModifier {
    let isBorderless: Bool
    let variant: A2UIButtonStyleConfiguration.Variant

    func body(content: Content) -> some View {
        if isBorderless {
            content
        } else {
            content.glassEffect(
                variant == .primary
                    ? .regular.tint(Color.appAccent).interactive()
                    : .regular.interactive(),
                in: .rect(cornerRadius: 12)
            )
        }
    }
}

/// Jackfield's card style: cards sit on plain surfaces with a soft hierarchical fill and no
/// glass, so dense content stays legible.
struct JackfieldPlainCardStyle: A2UICardStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.content
            .padding(16)
            .background(.fill.tertiary, in: .rect(cornerRadius: 12))
    }
}

/// Jackfield's text field style: the input control sits in regular Liquid Glass, with the
/// label above it and failing-check messages below, as the default style does.
struct JackfieldGlassTextFieldStyle: A2UITextFieldStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let label = configuration.label {
                label
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(configuration.hasError ? Color.red : Color.secondary)
            }

            configuration.field
                .padding(10)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
                .overlay {
                    if configuration.hasError {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.red, lineWidth: 1.5)
                    }
                }

            configuration.checkMessage
        }
    }
}

// MARK: - Tabs

/// The A2UI `Tabs` component with Jackfield styling: the tab bar is a row of Liquid Glass
/// pills that morph together in a `GlassEffectContainer`, and the selected tab's content
/// renders below a divider on the plain surface.
struct JackfieldTabs: View {
    let node: Node

    @State private var selectedIndex = 0

    private struct Tab: Identifiable {
        let id: Int
        let title: String
        let childNode: Node?
    }

    private var tabs: [Tab] {
        if let array = node.array(for: "tabs") {
            return array.enumerated().map { index, element in
                let dictionary = element as? ResolvedDictionary
                let title =
                    (dictionary?["title"] as? String)
                    ?? (dictionary?["title"] as? DataBinding<String>)?.value
                    ?? "Tab \(index + 1)"
                let child =
                    (dictionary?["child"] as? Node)
                    ?? node.allChildNodes.first { $0.id == (dictionary?["child"] as? String ?? "") }
                return Tab(id: index, title: title, childNode: child)
            }
        } else if let json = node.jsonValue(for: "tabs"), let array = json.arrayValue {
            return array.enumerated().map { index, item in
                let title = item["title"]?.stringValue ?? "Tab \(index + 1)"
                let childID = item["child"]?.stringValue ?? ""
                let child = node.allChildNodes.first { $0.id == childID }
                return Tab(id: index, title: title, childNode: child)
            }
        }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassEffectContainer(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tabs) { tab in
                            let isSelected = selectedIndex == tab.id
                            Button(
                                action: { selectedIndex = tab.id },
                                label: {
                                    Text(tab.title)
                                        .font(
                                            .subheadline.weight(
                                                isSelected ? .semibold : .regular))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .frame(minHeight: 44)
                                }
                            )
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .accessibilityIdentifier("a2ui-\(node.id)-tab-\(tab.id)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isTabBar)
                }
                .scrollIndicators(.hidden, axes: .horizontal)
            }

            Divider()

            if selectedIndex >= 0, selectedIndex < tabs.count,
                let childNode = tabs[selectedIndex].childNode {
                ComponentNodeView(node: childNode)
            }
        }
    }
}
