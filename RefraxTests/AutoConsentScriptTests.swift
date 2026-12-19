import Foundation
import Testing
import WebKit

@testable import Refrax

// MARK: - Test Tags

extension Tag {
    /// Tests for the script that dismisses cookie banners.
    @Tag static var autoConsent: Self
}

// MARK: - Script Tests

/// Runs the auto-consent script with the bundled rules in a real web view.
@Suite("AutoConsent script", .tags(.autoConsent), .serialized)
@MainActor
struct AutoConsentScriptTests {
    /// Filler that gives a page more elements than any banner on it.
    private static let article = String(repeating: "<p>Text <a href=\"#\">link</a> <span>more</span></p>", count: 40)

    /// A last rule that no page here matches before the others had their turn: its click marks the end of a pass.
    private static let endOfPass = ConsentRule(name: "End of pass", detect: ["#end-of-pass"], reject: ["#end-of-pass button"])

    private static let endOfPassMarkup = """
    <div id="end-of-pass"><button onclick="window.passEnded = true">end</button></div>
    """

    /// A web view showing `body` with the script applied, after the script acted or finished a pass.
    private func makeWebView(body: String, bodyAttributes: String = "") async throws -> WKWebView {
        let rules = AutoConsentRuleset.loadBundled().rules
        try #require(rules.contains { $0.heuristic == true }, "The bundled rules load with their heuristic rule")

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let page = """
        <html><head><style>
            html, body { margin: 0; }
            .wall { position: fixed; inset: 0; }
            .bar { position: fixed; left: 0; right: 0; bottom: 0; height: 80px; }
        </style></head>
        <body \(bodyAttributes)>\(body)\(Self.endOfPassMarkup)
        <script>window.clicks = [];</script></body></html>
        """
        webView.loadHTMLString(page, baseURL: URL(string: "https://example.com/"))
        // The blank page the web view starts on is already complete, so wait for this page's elements
        let isLoaded = "document.readyState === 'complete' && document.getElementById('end-of-pass') !== null"
        try await wait(for: isLoaded, in: webView)

        _ = try await webView.evaluateJavaScript(AutoConsentManager.injectionScript(rules: rules + [Self.endOfPass]))
        // A pass ends at the first rule that acts: a real rule's click or hide, or the marker rule
        try await wait(for: "window.passEnded === true || window.clicks.length > 0 || \(Self.anyHidden)", in: webView)
        // Hiding after a click comes 100 ms later
        try await Task.sleep(for: .milliseconds(300))
        return webView
    }

    private static let anyHidden = "[...document.querySelectorAll('[data-watch]')].some(el => el.style.display === 'none')"

    private func wait(for condition: String, in webView: WKWebView) async throws {
        for _ in 0 ..< 500 {
            if try await webView.evaluateJavaScript(condition) as? Bool == true {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out waiting for: \(condition)")
    }

    private func isShown(_ id: String, in webView: WKWebView) async throws -> Bool {
        let script = "getComputedStyle(document.getElementById('\(id)')).display !== 'none'"
        return try await webView.evaluateJavaScript(script) as? Bool == true
    }

    private func clicks(in webView: WKWebView) async throws -> [String] {
        try await webView.evaluateJavaScript("window.clicks") as? [String] ?? []
    }

    // MARK: Pages that only mention a banner

    @Test("A page frame whose utility class names a cookie banner variable stays visible")
    func utilityClassValueIsNoBanner() async throws {
        let webView = try await makeWebView(body: """
        <div id="frame" data-watch class="flex pb-[max(0px,calc(var(--x-cookie-banner-clearance)-var(--safe-area-bottom)))]">
            <main>\(Self.article)</main>
            <div id="toasts" data-watch class="fixed bottom-[var(--x-cookie-banner-clearance)]">Saved</div>
            <button id="follow" aria-label="Accept follow request" onclick="window.clicks.push('follow')">Accept</button>
        </div>
        """)

        #expect(try await isShown("frame", in: webView))
        #expect(try await isShown("toasts", in: webView))
        #expect(try await clicks(in: webView).isEmpty)
    }

    @Test("A body or page wrapper classed for its banner's state stays visible while the banner goes")
    func pageWrappersAreNoBanner() async throws {
        let webView = try await makeWebView(
            body: """
            <div id="app" data-watch class="app has-cookie-notice">
                <main>\(Self.article)</main>
                <button id="invite" aria-label="Accept invitation" onclick="window.clicks.push('invite')">Accept</button>
            </div>
            <div id="banner" data-watch class="bar site-cookie-notice">
                We use cookies.
                <button class="notice-accept" onclick="window.clicks.push('banner')">Fine</button>
            </div>
            """,
            bodyAttributes: "id=\"body\" class=\"cookie-banner-open\"",
        )

        #expect(try await isShown("body", in: webView))
        #expect(try await isShown("app", in: webView))
        #expect(try await clicks(in: webView) == ["banner"])
        #expect(try await isShown("banner", in: webView) == false)
    }

    @Test("A wrapper with no main element that fills the viewport and holds most of the page stays visible")
    func wrapperHoldingMostOfThePageIsNoBanner() async throws {
        let webView = try await makeWebView(body: """
        <div id="root" data-watch class="layout gdpr-banner-shown">
            <div>\(Self.article)</div>
            <button id="decline" class="decline-offer" onclick="window.clicks.push('decline')">No thanks</button>
        </div>
        """)

        #expect(try await isShown("root", in: webView))
        #expect(try await clicks(in: webView).isEmpty)
    }

    // MARK: Real banners

    @Test("A banner named by convention has its reject button clicked and is hidden")
    func conventionalBannerIsDismissed() async throws {
        let webView = try await makeWebView(body: """
        <main>\(Self.article)</main>
        <div id="banner" data-watch class="bar cookie-banner cookie-banner--visible">
            <button class="btn accept-all" onclick="window.clicks.push('accept')">Accept all</button>
            <button class="btn reject-all" onclick="window.clicks.push('reject')">Reject all</button>
        </div>
        """)

        #expect(try await clicks(in: webView) == ["reject"])
        #expect(try await isShown("banner", in: webView) == false)
    }

    @Test("A cookie wall over the whole viewport is still a banner")
    func cookieWallIsDismissed() async throws {
        let webView = try await makeWebView(body: """
        <div id="page">\(Self.article)</div>
        <div id="wall" data-watch class="wall cookie-consent-modal">
            <p>Before you continue</p>
            <button aria-label="Decline optional cookies" onclick="window.clicks.push('decline')">Decline</button>
        </div>
        """)

        #expect(try await clicks(in: webView) == ["decline"])
        #expect(try await isShown("wall", in: webView) == false)
        #expect(try await isShown("page", in: webView))
    }

    @Test("A banner with no button the rule knows is hidden")
    func buttonlessBannerIsHidden() async throws {
        let webView = try await makeWebView(body: """
        <main>\(Self.article)</main>
        <div id="banner" data-watch class="bar cookie-notice">This site uses cookies.</div>
        """)

        #expect(try await isShown("banner", in: webView) == false)
        #expect(try await clicks(in: webView).isEmpty)
    }

    @Test("A known CMP's own rule still clicks its reject button")
    func knownCMPIsDismissed() async throws {
        let webView = try await makeWebView(body: """
        <main>\(Self.article)</main>
        <div id="onetrust-consent-sdk" data-watch>
            <div id="onetrust-banner-sdk" class="bar">
                <button id="onetrust-accept-btn-handler" onclick="window.clicks.push('accept')">Accept</button>
                <button id="onetrust-reject-all-handler" onclick="window.clicks.push('reject')">Reject</button>
            </div>
        </div>
        """)

        #expect(try await clicks(in: webView) == ["reject"])
        #expect(try await isShown("onetrust-consent-sdk", in: webView) == false)
    }
}
