import SwiftUI

/// A list's section with a title or a note: the title small capitals over
/// it, the note a footnote under it, apart from the rows' words. On the
/// Mac the app's body font is set at the root, which a plain `Section`
/// would draw both in.
struct SharedSection<Header: View, Content: View, Footer: View>: View {
    private let header: Header
    private let content: Content
    private let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    init(header: Header, footer: Footer, @ViewBuilder content: () -> Content) {
        self.header = header
        self.content = content()
        self.footer = footer
    }

    var body: some View {
        Section {
            content
        } header: {
            header
                .font(SharedStyle.Fonts.sectionTitle)
                .tracking(0.5)
                .textCase(.uppercase)
        } footer: {
            footer
                .font(SharedStyle.Fonts.sectionNote)
                .textCase(nil)
        }
    }
}

extension SharedSection where Footer == EmptyView {
    init(header: Header, @ViewBuilder content: () -> Content) {
        self.init(header: header, footer: EmptyView(), content: content)
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header) { EmptyView() }
    }
}

extension SharedSection where Header == EmptyView {
    init(footer: Footer, @ViewBuilder content: () -> Content) {
        self.init(header: EmptyView(), footer: footer, content: content)
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension SharedSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }

    init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}
