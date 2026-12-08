import AppKit
import Foundation
import WebKit

final class StrictCSPBrowserControl: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var finished = false

    func run(bundlePath: String) throws {
        let bundle = try String(contentsOfFile: bundlePath, encoding: .utf8)
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.add(self, contentWorld: .page, name: "nativeAppearanceResult")
        let control = """
        document.addEventListener("DOMContentLoaded", async () => {
          try {
            const { NativeAppearanceMonitor } = NativeAppearanceBundle;
            const siteStyle = document.getElementById("site-cssom");
            const sheet = siteStyle.sheet;
            const originalDisabled = sheet.disabled;
            let disabledSetterOwner = CSSStyleSheet.prototype;
            while (disabledSetterOwner && !Object.getOwnPropertyDescriptor(disabledSetterOwner, "disabled")) {
              disabledSetterOwner = Object.getPrototypeOf(disabledSetterOwner);
            }
            const originalDisabledSetter = disabledSetterOwner && Object.getOwnPropertyDescriptor(disabledSetterOwner, "disabled").set;
            const originalInsert = Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "insertRule");
            const originalRules = () => [...sheet.cssRules].map((rule) => rule.cssText);
            const environment = {
              outputOwnership: {isOwnedNode: () => false, ownsAttribute: () => false},
              withOutputSuspended: (readWebsite) => readWebsite()
            };
            const monitor = new NativeAppearanceMonitor(document, environment);
            const initial = monitor.current();
            const controller = new AbortController();
            const changes = [];
            const stop = monitor.observe(() => changes.push(monitor.current()), controller.signal);
            const changesBeforeDisabledTransition = changes.length;
            sheet.disabled = true;
            await Promise.resolve();
            const disabledAtWebsiteValue = sheet.disabled === true;
            const appearanceWhileWebsiteStylesheetDisabled = monitor.current();
            sheet.disabled = originalDisabled;
            await Promise.resolve();
            const appearanceAfterWebsiteStylesheetReenabled = monitor.current();
            const disabledTransitionObserved = changes.length >= changesBeforeDisabledTransition + 2;
            sheet.insertRule("html { color-scheme: dark; background-color: rgb(20, 20, 20); }", sheet.cssRules.length);
            const afterOrdinarySheet = monitor.current();
            const adopted = new CSSStyleSheet();
            adopted.replaceSync("html { color-scheme: light; background-color: rgb(250, 250, 250); }");
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, adopted];
            await Promise.resolve();
            adopted.insertRule("html { color-scheme: dark; background-color: rgb(18, 18, 18); }", adopted.cssRules.length);
            const afterAdoptedSheet = monitor.current();
            await Promise.resolve();
            const rulesBeforeStop = originalRules();
            const changesAtStop = changes.length;
            controller.abort();
            stop();
            sheet.insertRule("body { color: rgb(30, 30, 30); }", sheet.cssRules.length);
            await Promise.resolve();
            const result = {
              pageScriptBlocked: globalThis.__pageScriptExecuted !== true,
              initial,
              disabledAtWebsiteValue,
              appearanceWhileWebsiteStylesheetDisabled,
              appearanceAfterWebsiteStylesheetReenabled,
              disabledTransitionObserved,
              disabledSetterRestored: disabledSetterOwner !== null &&
                Object.getOwnPropertyDescriptor(disabledSetterOwner, "disabled").set === originalDisabledSetter,
              afterOrdinarySheet,
              afterAdoptedSheet,
              changes,
              disabledPreserved: sheet.disabled === originalDisabled,
              siteRulesPreserved: JSON.stringify(originalRules().slice(0, rulesBeforeStop.length)) === JSON.stringify(rulesBeforeStop),
              wrappersRestored: Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "insertRule").value === originalInsert.value,
              stopped: changes.length === changesAtStop && changes.length >= 4 && globalThis.__pageScriptExecuted !== true
            };
            window.webkit.messageHandlers.nativeAppearanceResult.postMessage(result);
          } catch (error) {
            window.webkit.messageHandlers.nativeAppearanceResult.postMessage({error: String(error)});
          }
        }, {once: true});
        """
        controller.addUserScript(WKUserScript(
            source: bundle + "\n" + control,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        configuration.userContentController = controller
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
        webView.navigationDelegate = self
        NSApplication.shared.setActivationPolicy(.accessory)
        webView.loadHTMLString(
            """
            <!doctype html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; connect-src 'none'; object-src 'none'">
            <style id="site-cssom">html { color-scheme: light; background-color: rgb(250, 250, 250); } body { color: rgb(20, 20, 20); }</style>
            </head><body><script>globalThis.__pageScriptExecuted = true;</script><p>Strict CSP appearance control</p></body></html>
            """,
            baseURL: URL(string: "https://strict-csp.invalid/")
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.finish("Timed out waiting for the strict-CSP WebKit control", code: 1)
        }
        NSApplication.shared.run()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let result = message.body as? [String: Any] else {
            finish("The strict-CSP control returned an invalid result", code: 1)
            return
        }
        if let error = result["error"] as? String {
            finish("The strict-CSP control failed: \(error)", code: 1)
            return
        }
        let passed = result["pageScriptBlocked"] as? Bool == true &&
            result["initial"] as? String == "light" &&
            result["disabledAtWebsiteValue"] as? Bool == true &&
            result["appearanceWhileWebsiteStylesheetDisabled"] as? String == "unknown" &&
            result["appearanceAfterWebsiteStylesheetReenabled"] as? String == "light" &&
            result["disabledTransitionObserved"] as? Bool == true &&
            result["disabledSetterRestored"] as? Bool == true &&
            result["afterOrdinarySheet"] as? String == "dark" &&
            result["afterAdoptedSheet"] as? String == "dark" &&
            result["disabledPreserved"] as? Bool == true &&
            result["siteRulesPreserved"] as? Bool == true &&
            result["wrappersRestored"] as? Bool == true &&
            result["stopped"] as? Bool == true
        guard passed else {
            finish("Strict-CSP browser results did not meet the appearance control criteria: \(result)", code: 1)
            return
        }
        finish("Strict-CSP WKWebView control passed: \(result)", code: 0)
    }

    private func finish(_ message: String, code: Int32) {
        guard !finished else { return }
        finished = true
        print(message)
        NSApplication.shared.terminate(nil)
        exit(code)
    }
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: StrictCSPBrowserControl.swift <bundle-path>\n", stderr)
    exit(2)
}
try StrictCSPBrowserControl().run(bundlePath: CommandLine.arguments[1])
