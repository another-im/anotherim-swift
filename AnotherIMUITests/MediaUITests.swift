import XCTest

/// A chat's media from its info: the strip, the viewer, the whole gallery
/// and its kinds (links are not opened: they leave the app).
@MainActor
final class MediaUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openInfo(_ app: XCUIApplication) {
        openDetails(app, "alice.smith@example.org")
        shown(element(app, "media.strip.item"))
    }

    func testTheStripOpensTheViewer() {
        let app = launch()
        openInfo(app)
        tap(element(app, "media.strip.item"))
        let close = shown(element(app, "media.viewer.close"))
        app.swipeLeft()
        app.swipeRight()
        close.tap()
        gone(element(app, "media.viewer.close"))
        shown(element(app, "details.audio"))
    }

    func testTheViewerHidesItsChromeOnATap() {
        let app = launch()
        openInfo(app)
        tap(element(app, "media.strip.item"))
        shown(element(app, "media.viewer.close"))
        app.tap()
        gone(element(app, "media.viewer.close"))
        app.tap()
        tap(element(app, "media.viewer.close"))
    }

    func testAllMediaOpensTheGallery() {
        let app = launch()
        openInfo(app)
        scrolled(to: element(app, "media.all"), in: app).tap()
        let cells = app.descendants(matching: .any).matching(identifier: "media.cell")
        tap(cells.element(boundBy: 1))
        tap(element(app, "media.viewer.close"))
        shown(cells.firstMatch)
        app.swipeUp()
        shown(cells.firstMatch)
    }

    func testTheGallerySortsByKind() {
        let app = launch()
        openInfo(app)
        scrolled(to: element(app, "media.all"), in: app).tap()
        shown(element(app, "media.cell"))
        tap(element(app, "media.kind").buttons["Files"])
        shown(text(app, "Route 3.gpx"))
        tap(text(app, "Route 3.gpx"))
        tap(element(app, "media.kind").buttons["Voice"])
        gone(text(app, "Route 3.gpx"))
        tap(element(app, "media.kind").buttons["Links"])
        shown(text(app, "example.org/trails"))
        tap(element(app, "media.kind").buttons["Media"])
        shown(element(app, "media.cell"))
    }
}
