import Foundation

/// Scripts behind credential, card and contact autofill: field discovery, form
/// context and fills. ``AutoFillManager`` evaluates them in the focused field's frame.
nonisolated extension JavaScriptSnippets {
    // MARK: - Form Fill Helper

    /// JavaScript helper that uses the native HTMLInputElement/HTMLTextAreaElement value
    /// setter to bypass React/Vue/Angular framework interceptors, then dispatches
    /// proper input and change events so frameworks detect the value change.
    ///
    /// The `input` event is composed, as a typed one is, so a web component that
    /// listens on its host outside the field's shadow root still sees it.
    ///
    /// Defines `__refraxSetValue(el, value)` — call after interpolating into an IIFE.
    private static let nativeSetValue = """
    function __refraxSetValue(el, value) {
        var proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        var setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
        if (setter) { setter.call(el, value); } else { el.value = value; }
        el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertReplacementText' }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
    }
    """

    // MARK: - AutoFill DOM Helpers

    /// DOM helpers shared by every autofill script.
    ///
    /// Login fields often sit inside web components (Reddit's `faceplate-text-input`,
    /// Lit and Shoelace design systems), where `document.activeElement` is the
    /// component's host and `querySelectorAll` stops at the shadow boundary. These
    /// helpers walk open shadow roots so focus, labels, scopes and field order are
    /// read from the real `<input>`.
    ///
    /// Field roles follow Firefox's LoginManager and Chromium's password form parser:
    /// the username is the `autocomplete="username"` field, else the closest visible
    /// text-like field before the password field, in the same form (or the whole
    /// document for formless fields).
    ///
    /// Defines functions prefixed `__rfx` — interpolate inside an IIFE.
    static let autoFillDOMHelpers = """
    function __rfxDeepActive() {
        let el = document.activeElement;
        while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
        return el;
    }
    function __rfxParent(node) {
        const p = node.parentNode;
        return p && p.nodeType === 11 && p.host ? p.host : p;
    }
    function __rfxClosest(el, selector) {
        for (let n = el; n; n = __rfxParent(n)) {
            if (n.nodeType === 1 && n.matches(selector)) return n;
        }
        return null;
    }
    function __rfxScope(el) {
        if (!el) return document;
        return el.form || __rfxClosest(el, 'form') || document;
    }
    function __rfxInputs(root) {
        const out = [];
        function take(el) {
            if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') out.push(el);
            if (el.tagName === 'SLOT') {
                const assigned = el.assignedElements({ flatten: true });
                if (assigned.length) { assigned.forEach(take); return; }
            }
            // A host's light children render through its slots, in slot order.
            visit(el.shadowRoot || el);
        }
        function visit(node) {
            for (let c = node.firstElementChild; c; c = c.nextElementSibling) take(c);
        }
        if (root.shadowRoot) visit(root.shadowRoot);
        else visit(root);
        return out;
    }
    // The fields of a scope. A formless scope holds only fields outside any form, so a
    // formless login is never mixed with a form elsewhere on the page.
    function __rfxInputsIn(scope) {
        const inputs = __rfxInputs(scope);
        return scope === document ? inputs.filter(el => __rfxScope(el) === document) : inputs;
    }
    function __rfxVisible(el) {
        if (el.disabled || el.type === 'hidden') return false;
        if (typeof el.checkVisibility === 'function') {
            if (!el.checkVisibility({ visibilityProperty: true, checkVisibilityCSS: true })) return false;
        } else if (!el.getClientRects().length) {
            return false;
        }
        const r = el.getBoundingClientRect();
        return r.width > 1 && r.height > 1;
    }
    function __rfxAutocomplete(el) {
        const host = el.getRootNode().host;
        return (el.getAttribute('autocomplete') || (host && host.getAttribute('autocomplete')) || '').toLowerCase();
    }
    function __rfxIsPassword(el) {
        return el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'password';
    }
    function __rfxIsTextLike(el) {
        if (el.tagName !== 'INPUT') return false;
        const type = (el.type || 'text').toLowerCase();
        if (!['text', 'email', 'tel', 'url', 'number'].includes(type)) return false;
        return !/(one-time-code|cc-|street-address|address-line|postal-code)/.test(__rfxAutocomplete(el));
    }
    function __rfxPrecedesPassword(el, inputs) {
        if (!__rfxIsTextLike(el)) return false;
        const index = inputs.indexOf(el);
        if (index < 0) return false;
        for (let i = index + 1; i < inputs.length; i++) {
            const next = inputs[i];
            if (__rfxIsPassword(next)) return __rfxVisible(next);
            if (__rfxIsTextLike(next) && __rfxVisible(next)) return false;
        }
        return false;
    }
    function __rfxIsTaggedUsername(el) {
        return /\\b(username|webauthn)\\b/.test(__rfxAutocomplete(el));
    }
    // The username nearest before the password, so a page with a second login
    // (a header mini-login) never lends its field.
    function __rfxUsernameFor(passwordField, inputs) {
        const usable = inputs.filter(el => __rfxIsTextLike(el) && __rfxVisible(el));
        if (!passwordField) {
            return usable.find(__rfxIsTaggedUsername)
                || usable.find(el => __rfxAutocomplete(el).includes('email')) || null;
        }
        const end = inputs.indexOf(passwordField);
        const before = usable.filter(el => inputs.indexOf(el) < end);
        return before.filter(__rfxIsTaggedUsername).pop() || before.pop() || null;
    }
    function __rfxText(node) {
        return node ? (node.textContent || '').replace(/\\s+/g, ' ').trim() : '';
    }
    function __rfxLabel(el) {
        const parts = [];
        if (el.labels) for (const l of el.labels) parts.push(__rfxText(l));
        const root = el.getRootNode();
        const ids = (el.getAttribute('aria-labelledby') || '').split(/\\s+/).filter(Boolean);
        for (const id of ids) {
            const n = root.getElementById ? root.getElementById(id) : null;
            if (n) parts.push(__rfxText(n));
        }
        parts.push(el.getAttribute('aria-label') || '', el.getAttribute('title') || '');
        const host = root.host;
        if (host) {
            for (const attr of ['label', 'aria-label', 'title']) parts.push(host.getAttribute(attr) || '');
            if (host.id) {
                const hostRoot = host.getRootNode();
                const forHost = hostRoot.querySelector ? hostRoot.querySelector('label[for="' + CSS.escape(host.id) + '"]') : null;
                if (forHost) parts.push(__rfxText(forHost));
            }
        }
        const label = parts.filter(Boolean).join(' ').slice(0, 200);
        return label || null;
    }
    function __rfxDescribe(el, scopeInputs) {
        const host = el.getRootNode().host;
        const attr = (name) => el.getAttribute(name) || (host ? host.getAttribute(name) : null) || null;
        const rect = el.getBoundingClientRect();
        return {
            tagName: el.tagName,
            type: (el.type || 'text').toLowerCase(),
            name: el.name || attr('name'),
            id: el.id || (host ? host.id : null) || null,
            placeholder: el.placeholder || attr('placeholder'),
            label: __rfxLabel(el),
            autocomplete: attr('autocomplete'),
            hasValue: !!(el.value && el.value.length > 0),
            precedesPassword: __rfxIsTextLike(el)
                && __rfxPrecedesPassword(el, scopeInputs || __rfxInputsIn(__rfxScope(el))),
            rect: { x: rect.left, y: rect.top, width: rect.width, height: rect.height }
        };
    }
    """

    // MARK: - Focused Field

    /// Gets the bounding rect of the focused field, inside shadow roots too.
    ///
    /// Returns: `{ x, y, width, height }` or null if nothing is focused
    static let activeElementRect = """
    (function() {
        \(autoFillDOMHelpers)
        const el = __rfxDeepActive();
        if (!el) return null;
        const rect = el.getBoundingClientRect();
        return { x: rect.left, y: rect.top, width: rect.width, height: rect.height };
    })();
    """

    /// Describes the focused field for autofill field detection.
    ///
    /// Returns: `{ inSubframe: true }` when focus is inside an iframe (that frame's
    /// reporter owns the field), `{ unchanged: true }` while the user types in the field
    /// already described, null when no input or textarea is focused, or the
    /// `__rfxDescribe` descriptor.
    static let focusedFieldDescriptor = """
    (function() {
        \(autoFillDOMHelpers)
        const el = __rfxDeepActive();
        if (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) return { inSubframe: true };
        if (!el || !['INPUT', 'TEXTAREA'].includes(el.tagName)) return null;
        // Editor state changes on every keystroke. Once the focused field holds text
        // there is nothing to offer, so skip the form walk until focus moves.
        if (el === window.__refraxAutoFillLastField && el.value) return { unchanged: true };
        window.__refraxAutoFillLastField = el;
        return __rfxDescribe(el);
    })();
    """

    // MARK: - AutoFill

    /// Extracts form context information to determine login vs registration form.
    ///
    /// Use with `evaluateJavaScript()`.
    ///
    /// Returns: JSON object with:
    /// - `formText`: Combined text from form labels, buttons, and headings
    /// - `passwordFieldCount`: Number of password fields in the form (2+ suggests registration with confirmation)
    /// - `hasNewPasswordHint`: Whether autocomplete="new-password" is present
    /// - `hasCurrentPasswordHint`: Whether autocomplete="current-password" is present
    /// - `fieldHasValue`: Whether the focused field already has a value
    /// - `isConfirmPasswordField`: Whether this is a confirm/verify password field
    /// - `passwordFieldIndex`: Index of this password field (0 = first, 1 = second/confirm, -1 = not password)
    static let formContext = """
    (function() {
        \(autoFillDOMHelpers)
        const el = __rfxDeepActive();
        if (!el) return null;

        const scope = __rfxScope(el);
        const inputs = __rfxInputsIn(scope);
        const passwordFields = inputs.filter(f => __rfxIsPassword(f) && (f === el || __rfxVisible(f)));
        const hasNewPassword = passwordFields.some(f => __rfxAutocomplete(f).includes('new-password'));
        const hasCurrentPassword = passwordFields.some(f => __rfxAutocomplete(f).includes('current-password'));
        const fieldHasValue = !!(el.value && el.value.length > 0);

        let isConfirmPasswordField = false;
        let passwordFieldIndex = -1;

        if (__rfxIsPassword(el)) {
            const combined = [el.id, el.name, el.placeholder, __rfxAutocomplete(el), __rfxLabel(el)]
                .map(s => (s || '').toLowerCase()).join(' ');
            const confirmPatterns = ['confirm', 'verify', 'repeat', 'retype', 're-type', 're_type', 'password2', 'pass2', 'pwd2'];
            isConfirmPasswordField = confirmPatterns.some(p => combined.includes(p));

            passwordFieldIndex = passwordFields.indexOf(el);
            if (passwordFields.length >= 2 && passwordFieldIndex >= 1) {
                isConfirmPasswordField = true;
            }
        }

        let formText = document.title;
        if (scope !== document) {
            const labels = Array.from(scope.querySelectorAll('label')).map(l => l.textContent).join(' ');
            const buttons = Array.from(scope.querySelectorAll('button, input[type="submit"]')).map(b => b.textContent || b.value).join(' ');
            const headings = Array.from(scope.querySelectorAll('h1, h2, h3, h4')).map(h => h.textContent).join(' ');
            formText = labels + ' ' + buttons + ' ' + headings + ' ' + document.title;
        }

        return JSON.stringify({
            formText: formText,
            passwordFieldCount: passwordFields.length,
            hasNewPasswordHint: hasNewPassword,
            hasCurrentPasswordHint: hasCurrentPassword,
            fieldHasValue: fieldHasValue,
            isConfirmPasswordField: isConfirmPasswordField,
            passwordFieldIndex: passwordFieldIndex
        });
    })();
    """

    /// Fills a new password into the password fields of the focused field's form.
    ///
    /// Fills the `new-password` fields when the form marks any (a change-password
    /// form keeps its current password), otherwise every visible password field,
    /// so a registration form's confirm field gets the same value.
    ///
    /// - Parameter password: The password to fill (will be JSON encoded)
    /// - Returns: Script that returns the number of fields filled
    static func fillAllPasswordFields(_ password: String) -> String {
        let escaped = jsonEncode(password)
        return """
        (function() {
            \(autoFillDOMHelpers)
            \(nativeSetValue)
            const el = __rfxDeepActive();
            if (!el) return 0;

            const passwordFields = __rfxInputsIn(__rfxScope(el))
                .filter(f => __rfxIsPassword(f) && !f.readOnly && (f === el || __rfxVisible(f)));
            const newPasswordFields = passwordFields.filter(f => __rfxAutocomplete(f).includes('new-password'));
            const targets = newPasswordFields.length ? newPasswordFields : passwordFields;

            for (const field of targets) {
                __refraxSetValue(field, \(escaped));
            }
            return targets.length;
        })();
        """
    }

    /// Fills form fields with credentials.
    ///
    /// Field roles follow Firefox's LoginManager and the WHATWG autofill hints:
    /// - A focused text-like field is the username field; a focused password field is the password field.
    /// - Password: the focused one; after a focused username, the first `current-password`
    ///   field after it, else the first visible password after it; otherwise the first
    ///   `current-password` field, else the first visible password field.
    /// - Username: the focused one, else the nearest `autocomplete="username"` field before
    ///   the password, else the closest visible text-like field before it.
    /// - A username field that already holds text keeps it unless it is the focused field.
    /// - Read-only and disabled fields are left alone.
    ///
    /// Fields are found across open shadow roots, in the focused field's form or,
    /// for formless fields, the whole document.
    ///
    /// - Parameters:
    ///   - password: The password to fill
    ///   - username: The username to fill
    /// - Returns: Script for use with `evaluateJavaScript()`
    static func fillCredentials(
        password: String,
        username: String,
    ) -> String {
        let passwordJSON = jsonEncode(password)
        let usernameJSON = jsonEncode(username)

        return """
        (function() {
            \(autoFillDOMHelpers)
            \(nativeSetValue)
            const focused = __rfxDeepActive();
            const focusedField = focused && ['INPUT', 'TEXTAREA'].includes(focused.tagName) ? focused : null;
            const scope = __rfxScope(focusedField);
            const inputs = __rfxInputsIn(scope);
            const passwords = inputs.filter(f => __rfxIsPassword(f) && (f === focusedField || __rfxVisible(f)));

            let passwordField = null;
            let usernameField = null;
            if (focusedField && __rfxIsPassword(focusedField)) {
                passwordField = focusedField;
            } else if (focusedField && __rfxIsTextLike(focusedField)) {
                usernameField = focusedField;
            }

            if (!passwordField) {
                const isCurrent = p => __rfxAutocomplete(p).includes('current-password');
                if (usernameField) {
                    // Only a password after the focused username belongs to its login.
                    const after = passwords.filter(p => inputs.indexOf(p) > inputs.indexOf(usernameField));
                    passwordField = after.find(isCurrent) || after[0] || null;
                } else {
                    passwordField = passwords.find(isCurrent) || passwords[0] || null;
                }
            }
            if (!usernameField) {
                usernameField = __rfxUsernameFor(passwordField, inputs);
            }

            const fillable = (el) => el && !el.disabled && !el.readOnly;
            let filledUsername = false;
            let filledPassword = false;

            if (fillable(usernameField) && (usernameField === focusedField || !usernameField.value)) {
                __refraxSetValue(usernameField, \(usernameJSON));
                filledUsername = true;
            }
            if (fillable(passwordField)) {
                __refraxSetValue(passwordField, \(passwordJSON));
                filledPassword = true;
            }

            // Focus the submit button so Return signs in.
            if (filledPassword && scope !== document) {
                const submit = scope.querySelector('button[type="submit"], input[type="submit"], button:not([type])');
                if (submit) submit.focus();
            }

            return { filledUsername, filledPassword };
        })();
        """
    }

    /// Locates the iframe hosting a sub-frame and returns its content-box origin.
    ///
    /// Run in the main frame. Matches the iframe by `src` (exact, then by origin
    /// prefix as a fallback for post-load URL drift), and returns the top-left of
    /// its content box — the iframe's viewport rect shifted in by its own border
    /// and padding — so a field rect measured inside the sub-frame can be lifted
    /// into top-view coordinates. Ambiguous matches (two iframes, same source)
    /// return null rather than guess.
    ///
    /// - Parameter source: The sub-frame's `location.href`.
    /// - Returns: `{ x, y }` in top-view coordinates, or null.
    static func iframeContentOffset(forSource source: String) -> String {
        let sourceJSON = jsonEncode(source)
        return """
        (function() {
            const source = \(sourceJSON);
            const frames = Array.from(document.querySelectorAll('iframe'));

            let match = null;
            for (const frame of frames) {
                if (frame.src === source) {
                    if (match) return null;
                    match = frame;
                }
            }

            if (!match) {
                let originMatch = null;
                for (const frame of frames) {
                    try {
                        if (frame.src && source.indexOf(new URL(frame.src).origin) === 0) {
                            if (originMatch) return null;
                            originMatch = frame;
                        }
                    } catch (e) {}
                }
                match = originMatch;
            }

            if (!match) return null;

            const rect = match.getBoundingClientRect();
            const style = getComputedStyle(match);
            const borderLeft = parseFloat(style.borderLeftWidth) || 0;
            const borderTop = parseFloat(style.borderTopWidth) || 0;
            const paddingLeft = parseFloat(style.paddingLeft) || 0;
            const paddingTop = parseFloat(style.paddingTop) || 0;

            return {
                x: rect.left + borderLeft + paddingLeft,
                y: rect.top + borderTop + paddingTop
            };
        })();
        """
    }
}
