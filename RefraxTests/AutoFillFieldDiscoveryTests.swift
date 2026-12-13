import Foundation
import Testing
import WebKit

@testable import Refrax

// MARK: - Detector Signals

@Suite("AutoFillFieldDetector login signals", .tags(.autoFillManager))
@MainActor
struct AutoFillFieldDetectorLoginSignalTests {
    private func detect(
        label: String? = nil,
        placeholder: String? = nil,
        name: String? = nil,
        autocomplete: String? = nil,
        type: WKInputType = .text,
        id: String? = nil,
        precedesPassword: Bool = false,
    ) -> AutoFillFieldDetector.FieldType {
        AutoFillFieldDetector.detectFieldType(
            label: label,
            placeholder: placeholder,
            name: name,
            autocomplete: autocomplete,
            inputType: type,
            id: id,
            precedesPasswordField: precedesPassword,
        )
    }

    @Test("autocomplete=off keeps a password field fillable")
    func autocompleteOffPassword() {
        #expect(detect(autocomplete: "off", type: .password) == .credential)
    }

    @Test("autocomplete=off keeps a labeled username field fillable")
    func autocompleteOffUsername() {
        #expect(detect(label: "Username", autocomplete: "off") == .credential)
    }

    @Test("autocomplete=off still suppresses contact suggestions")
    func autocompleteOffContact() {
        #expect(detect(label: "Street Address", autocomplete: "off") == .none)
    }

    @Test("The field before a password field is the username, whatever its name")
    func precedingFieldIsUsername() {
        #expect(detect(name: "identifier", precedesPassword: true) == .credential)
        #expect(detect(name: "loginfmt", type: .phone, precedesPassword: true) == .credential)
    }

    @Test("An unlabeled field with no password after it is not a credential")
    func unlabeledFieldWithoutPassword() {
        #expect(detect(name: "identifier") == .none)
    }

    @Test("Excluded fields stay excluded before a password field")
    func excludedBeforePassword() {
        #expect(detect(label: "Search", precedesPassword: true) == .none)
        #expect(detect(label: "Captcha", precedesPassword: true) == .none)
    }

    @Test("camelCase and snake_case identifiers are read as words")
    func identifierNormalization() {
        #expect(detect(name: "loginEmail") == .credential)
        #expect(detect(id: "user_name") == .credential)
        #expect(detect(name: "otpCode", type: .number) == .oneTimeCode)
    }

    @Test("Short keywords match whole words only")
    func shortKeywordsMatchWholeWords() {
        #expect(detect(label: "Hotel") == .none, "tel is a phone keyword")
        #expect(detect(label: "Stage name", name: "username") == .credential, "tag is an exclusion keyword")
        #expect(detect(label: "Tel") == .contact)
    }

    @Test("Digits end a word, and split identifiers still match long keywords")
    func digitsAndSplitIdentifiers() {
        #expect(detect(name: "tel1", type: .phone) == .contact)
        #expect(detect(name: "oneTimeCode", type: .number) == .oneTimeCode)
        #expect(detect(name: "cardNum") == .creditCard)
    }

    @Test("A signup name field before the password stays a contact field")
    func nameBeforePassword() {
        #expect(detect(label: "Last name", precedesPassword: true) == .contact)
    }

    @Test("A phone field outside a login form is a contact field")
    func phoneOutsideLogin() {
        #expect(detect(label: "Phone number", type: .phone) == .contact)
    }

    @Test("Shadow-DOM component label reaches the detector")
    func componentLabel() {
        #expect(detect(label: "Email or username", name: "username") == .credential)
    }

    @Test("normalize splits separators and camelCase humps")
    func normalizeText() {
        #expect(AutoFillFieldDetector.normalize("loginEmail") == "login email")
        #expect(AutoFillFieldDetector.normalize("E-Mail-Adresse") == "e mail adresse")
        #expect(AutoFillFieldDetector.normalize("user_name") == "user name")
    }
}

// MARK: - Field Discovery Scripts

/// Runs the autofill scripts in a real web view against login pages built the ways sites build them.
@Suite("AutoFill field discovery scripts", .tags(.autoFillManager), .serialized)
@MainActor
struct AutoFillFieldDiscoveryScriptTests {
    /// A login made of web components with open shadow roots, labeled by the host, as Reddit's is.
    private static let componentLogin = """
    <script>
    customElements.define('text-field', class extends HTMLElement {
        connectedCallback() {
            const root = this.attachShadow({ mode: 'open' });
            const input = document.createElement('input');
            input.type = this.getAttribute('type') || 'text';
            input.name = this.getAttribute('name');
            root.appendChild(input);
            input.addEventListener('input', () => { this.value = input.value; });
        }
    });
    </script>
    <form id="login">
        <text-field id="user" name="username" label="Email or username"></text-field>
        <text-field id="pass" name="password" type="password" label="Password"></text-field>
        <button type="submit">Log In</button>
    </form>
    <script>
    window.hostInputs = 0;
    document.getElementById('user').addEventListener('input', () => { window.hostInputs++; });
    </script>
    """

    /// A formless login whose username has no telling name and whose password opts out of autocomplete.
    private static let formlessLogin = """
    <div>
        <input id="search" type="search" placeholder="Search">
        <input id="ident" name="identifier">
        <input id="trap" name="email" style="display:none">
        <input id="pass" type="password" autocomplete="off">
    </div>
    <form><input id="other" type="password"></form>
    """

    /// A change-password form with a current, new and confirm field.
    private static let changePassword = """
    <form>
        <input id="current" type="password" autocomplete="current-password">
        <input id="new" type="password" autocomplete="new-password">
        <input id="confirm" type="password" autocomplete="new-password">
    </form>
    """

    /// A formless header mini-login above the page's main formless login.
    private static let twoLogins = """
    <div id="header">
        <input id="headerUser" autocomplete="username">
        <input id="headerPass" type="password" autocomplete="current-password">
    </div>
    <div id="main">
        <input id="mainUser" autocomplete="username">
        <input id="mainPass" type="password" autocomplete="current-password">
    </div>
    """

    /// A component that slots its light-DOM username before its own password field.
    private static let slottedLogin = """
    <script>
    customElements.define('login-box', class extends HTMLElement {
        connectedCallback() {
            const root = this.attachShadow({ mode: 'open' });
            root.innerHTML = '<slot></slot><input id="inner" type="password">';
        }
    });
    </script>
    <login-box id="box"><input id="slotted" name="identifier"></login-box>
    """

    /// A username step shown before the password step.
    private static let usernameStep = """
    <form>
        <input id="user" type="email" autocomplete="username">
    </form>
    """

    private func makeWebView(_ html: String, readyCheck: String) async throws -> WKWebView {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        webView.loadHTMLString(html, baseURL: URL(string: "https://example.com/"))
        let isLoaded = "document.readyState === 'complete' && (\(readyCheck))"
        for _ in 0 ..< 250 {
            if try await webView.evaluateJavaScript(isLoaded) as? Bool == true {
                return webView
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Fixture page never finished loading")
        return webView
    }

    private func run(_ script: String, in webView: WKWebView) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    private func value(of expression: String, in webView: WKWebView) async throws -> String? {
        try await webView.evaluateJavaScript(expression) as? String
    }

    // MARK: Shadow DOM

    @Test("A field inside a shadow root is described from the real input")
    func shadowFieldDescribed() async throws {
        let webView = try await makeWebView(Self.componentLogin, readyCheck: "!!document.getElementById('pass')?.shadowRoot")
        _ = try await run("document.getElementById('user').shadowRoot.querySelector('input').focus()", in: webView)

        let descriptor = try #require(try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView) as? [String: Any])

        #expect(descriptor["tagName"] as? String == "INPUT")
        #expect(descriptor["name"] as? String == "username")
        #expect((descriptor["label"] as? String)?.contains("Email or username") == true)
        #expect(descriptor["precedesPassword"] as? Bool == true)
    }

    @Test("The focused-field rect is the shadow input's rect")
    func shadowFieldRect() async throws {
        let webView = try await makeWebView(Self.componentLogin, readyCheck: "!!document.getElementById('pass')?.shadowRoot")
        _ = try await run("document.getElementById('pass').shadowRoot.querySelector('input').focus()", in: webView)

        let rect = try #require(try await run(JavaScriptSnippets.activeElementRect, in: webView) as? [String: Any])

        #expect((rect["width"] as? Double ?? 0) > 1)
    }

    @Test("Credentials fill both shadow inputs and the host hears the input event")
    func shadowFill() async throws {
        let webView = try await makeWebView(Self.componentLogin, readyCheck: "!!document.getElementById('pass')?.shadowRoot")
        _ = try await run("document.getElementById('pass').shadowRoot.querySelector('input').focus()", in: webView)

        let result = try #require(try await run(
            JavaScriptSnippets.fillCredentials(password: "hunter2", username: "kiri"),
            in: webView,
        ) as? [String: Bool])

        #expect(result["filledUsername"] == true)
        #expect(result["filledPassword"] == true)
        #expect(try await value(of: "document.getElementById('user').shadowRoot.querySelector('input').value", in: webView) == "kiri")
        #expect(try await value(of: "document.getElementById('pass').shadowRoot.querySelector('input').value", in: webView) == "hunter2")
        #expect(try await run("window.hostInputs", in: webView) as? Int == 1)
    }

    @Test("Form context counts password fields inside shadow roots")
    func shadowFormContext() async throws {
        let webView = try await makeWebView(Self.componentLogin, readyCheck: "!!document.getElementById('pass')?.shadowRoot")
        _ = try await run("document.getElementById('pass').shadowRoot.querySelector('input').focus()", in: webView)

        let json = try #require(try await run(JavaScriptSnippets.formContext, in: webView) as? String)
        let context = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        #expect(context["passwordFieldCount"] as? Int == 1)
        #expect(context["fieldHasValue"] as? Bool == false)
        #expect(context["isConfirmPasswordField"] as? Bool == false)
    }

    // MARK: Formless and Honeypot

    @Test("A formless username is the visible field right before the password")
    func formlessUsername() async throws {
        let webView = try await makeWebView(Self.formlessLogin, readyCheck: "!!document.getElementById('other')")
        _ = try await run("document.getElementById('ident').focus()", in: webView)

        let descriptor = try #require(try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView) as? [String: Any])
        #expect(descriptor["precedesPassword"] as? Bool == true)

        _ = try await run("document.getElementById('search').focus()", in: webView)
        let search = try #require(try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView) as? [String: Any])
        #expect(search["precedesPassword"] as? Bool == false)
    }

    @Test("Filling from the password skips a hidden honeypot field")
    func honeypotSkipped() async throws {
        let webView = try await makeWebView(Self.formlessLogin, readyCheck: "!!document.getElementById('other')")
        _ = try await run("document.getElementById('pass').focus()", in: webView)

        _ = try await run(JavaScriptSnippets.fillCredentials(password: "hunter2", username: "kiri"), in: webView)

        #expect(try await value(of: "document.getElementById('ident').value", in: webView) == "kiri")
        #expect(try await value(of: "document.getElementById('trap').value", in: webView)?.isEmpty == true)
        #expect(try await value(of: "document.getElementById('pass').value", in: webView) == "hunter2")
    }

    // MARK: Pages With Two Logins

    @Test("The main login's password brings the main username, not the header's")
    func nearestUsername() async throws {
        let webView = try await makeWebView(Self.twoLogins, readyCheck: "!!document.getElementById('mainPass')")
        _ = try await run("document.getElementById('mainPass').focus()", in: webView)

        _ = try await run(JavaScriptSnippets.fillCredentials(password: "hunter2", username: "kiri"), in: webView)

        #expect(try await value(of: "document.getElementById('mainUser').value", in: webView) == "kiri")
        #expect(try await value(of: "document.getElementById('headerUser').value", in: webView)?.isEmpty == true)
    }

    @Test("The main login's username brings the password after it, not the header's")
    func nearestPassword() async throws {
        let webView = try await makeWebView(Self.twoLogins, readyCheck: "!!document.getElementById('mainPass')")
        _ = try await run("document.getElementById('mainUser').focus()", in: webView)

        _ = try await run(JavaScriptSnippets.fillCredentials(password: "hunter2", username: "kiri"), in: webView)

        #expect(try await value(of: "document.getElementById('mainPass').value", in: webView) == "hunter2")
        #expect(try await value(of: "document.getElementById('headerPass').value", in: webView)?.isEmpty == true)
    }

    @Test("A slotted username sorts before the component's own password field")
    func slottedOrder() async throws {
        let webView = try await makeWebView(Self.slottedLogin, readyCheck: "!!document.getElementById('box')?.shadowRoot")
        _ = try await run("document.getElementById('slotted').focus()", in: webView)

        let descriptor = try #require(try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView) as? [String: Any])

        #expect(descriptor["precedesPassword"] as? Bool == true)
    }

    @Test("Typing in a described field skips the form walk")
    func typingSkipsWalk() async throws {
        let webView = try await makeWebView(Self.formlessLogin, readyCheck: "!!document.getElementById('other')")
        _ = try await run("document.getElementById('ident').focus()", in: webView)
        _ = try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView)
        _ = try await run("document.getElementById('ident').value = 'k'", in: webView)

        let repeated = try #require(try await run(JavaScriptSnippets.focusedFieldDescriptor, in: webView) as? [String: Any])

        #expect(repeated["unchanged"] as? Bool == true)
    }

    @Test("A formless login ignores a form's password field elsewhere on the page")
    func formlessScopeExcludesForms() async throws {
        let webView = try await makeWebView(Self.formlessLogin, readyCheck: "!!document.getElementById('other')")
        _ = try await run("document.getElementById('pass').focus()", in: webView)

        let json = try #require(try await run(JavaScriptSnippets.formContext, in: webView) as? String)
        let context = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        #expect(context["passwordFieldCount"] as? Int == 1)
        #expect(context["isConfirmPasswordField"] as? Bool == false)
    }

    // MARK: Multi-Step and Change Password

    @Test("A username step fills the focused field alone")
    func usernameStepFill() async throws {
        let webView = try await makeWebView(Self.usernameStep, readyCheck: "!!document.getElementById('user')")
        _ = try await run("document.getElementById('user').focus()", in: webView)

        let result = try #require(try await run(
            JavaScriptSnippets.fillCredentials(password: "hunter2", username: "kiri"),
            in: webView,
        ) as? [String: Bool])

        #expect(result["filledUsername"] == true)
        #expect(result["filledPassword"] == false)
        #expect(try await value(of: "document.getElementById('user').value", in: webView) == "kiri")
    }

    @Test("A generated password goes into the new-password fields only")
    func generatedPasswordSkipsCurrent() async throws {
        let webView = try await makeWebView(Self.changePassword, readyCheck: "!!document.getElementById('confirm')")
        _ = try await run("document.getElementById('new').focus()", in: webView)

        let count = try await run(JavaScriptSnippets.fillAllPasswordFields("Xy7-generated"), in: webView) as? Int

        #expect(count == 2)
        #expect(try await value(of: "document.getElementById('current').value", in: webView)?.isEmpty == true)
        #expect(try await value(of: "document.getElementById('confirm').value", in: webView) == "Xy7-generated")
    }
}
