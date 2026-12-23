import XCTest
@testable import UsunCore

final class PageMenuTests: XCTestCase {
    private func menu(_ target: PageMenuTarget, split: Bool = true) -> PageMenu {
        PageMenu(for: target, resolver: AddressResolver(searchEngine: .google), canSplit: split)
    }

    private func titles(_ menu: PageMenu) -> [[String]] { menu.groups.map { $0.map(\.title) } }

    func testALink() {
        let link = PageMenuTarget(pageURL: "https://a.com/", linkURL: "https://b.com/x")
        XCTAssertEqual(titles(menu(link)), [["Open Link in New Tab", "Open Link in New Window", "Open Link in Split View",
                                             "Download Linked File", "Copy Link Address"]])
        XCTAssertFalse(titles(menu(link, split: false))[0].contains("Open Link in Split View"))
        XCTAssertNil(menu(link).search)
    }

    func testALinkedImageHasBothGroups() {
        let target = PageMenuTarget(linkURL: "https://b.com/", mediaURL: "https://b.com/i.png", media: .image)
        XCTAssertEqual(titles(menu(target)).last, ["Open Image in New Tab", "Save Image to Downloads", "Copy Image", "Copy Image Address"])
        XCTAssertEqual(menu(target).groups.count, 2)
    }

    func testAStreamedVideoCannotBeSavedOrOpened() {
        XCTAssertEqual(titles(menu(PageMenuTarget(mediaURL: "blob:https://b.com/1", media: .video))), [["Copy Video Address"]])
    }

    func testUnsafeLinksOnlyCopy() {
        for link in ["javascript:alert(1)", "data:text/html,x", "file:///etc/hosts"] {
            XCTAssertEqual(titles(menu(PageMenuTarget(pageURL: "https://a.com/", linkURL: link))), [["Copy Link Address"]], link)
        }
        XCTAssertEqual(titles(menu(PageMenuTarget(pageURL: "file:///a.html", linkURL: "file:///b.html")))[0].first, "Open Link in New Tab")
    }

    func testAnEmailLink() {
        XCTAssertEqual(menu(PageMenuTarget(linkURL: "mailto:a%2Bb@c.com?subject=Hi")).groups,
                       [[PageMenuItem(title: "Copy Email Address", action: .copyText("a+b@c.com"))]])
    }

    func testTheSelection() {
        XCTAssertEqual(menu(PageMenuTarget(selection: " Terra\n Casa ")).search?.title, "Search Google for “Terra Casa”")
        XCTAssertEqual(menu(PageMenuTarget(selection: "b.com/x")).search,
                       PageMenuItem(title: "Go to b.com/x", action: .show(URL(string: "https://b.com/x")!)))
        XCTAssertEqual(menu(PageMenuTarget(selection: "file:///etc/hosts")).search?.title, "Search Google for “file:///etc/hosts”")
        XCTAssertEqual(menu(PageMenuTarget(selection: String(repeating: "a", count: 80))).search?.title.count, 50)
        XCTAssertNil(menu(PageMenuTarget(selection: " \n")).search)
    }
}
