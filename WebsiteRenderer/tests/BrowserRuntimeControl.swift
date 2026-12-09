import AppKit
import CoreFoundation
import Foundation
import WebKit

final class BrowserRuntimeControl: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var bridgeSource = ""
    private var finished = false
    private var passedControls = Set<String>()
    private var controlResults: [String: Any] = [:]

    func run() {
        let packageRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let bridge = read("main-world/inline-style-bridge.js", from: packageRoot)
        bridgeSource = bridge
        let renderer = read(".build/vendor/darkreader.js", from: packageRoot)
        let lease = read("src/inline-style-lease.mjs", from: packageRoot)
        let effect = read("src/applied-effect.mjs", from: packageRoot)
        let bootstrap = read("tests/browser-runtime-bootstrap.js", from: packageRoot)
        let nativeControl = read("tests/browser-runtime-native-control.js", from: packageRoot)

        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        let isolatedWorld = WKContentWorld.world(name: "WebsiteRendererControl")
        controller.add(self, contentWorld: isolatedWorld, name: "rendererControlReady")
        controller.add(self, contentWorld: .page, name: "rendererNativeControl")
        let descriptorCapture = """
        const nativeSetPropertyDescriptor =
          Object.getOwnPropertyDescriptor(CSSStyleDeclaration.prototype, "setProperty");
        const nativeReplaceDescriptor =
          Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "replace");
        const nativeCssRulesDescriptor =
          Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "cssRules");
        const nativeAdoptedStyleSheetsDescriptor =
          Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets");
        if (typeof nativeReplaceDescriptor?.value !== "function") {
          throw new Error("CSSStyleSheet.replace is unavailable in the WKWebView control");
        }
        if (typeof nativeCssRulesDescriptor?.get !== "function" ||
            typeof nativeAdoptedStyleSheetsDescriptor?.get !== "function") {
          throw new Error("Native stylesheet getters are unavailable in the WKWebView control");
        }
        let releasePendingReplacement;
        const pendingReplacementMarker = "/* bridge-retirement-pending-replacement */";
        const nativeReplace = nativeReplaceDescriptor.value;
        const fixtureReplace = function (...args) {
          if (args[0] === pendingReplacementMarker) {
            return new Promise((resolve) => {
              releasePendingReplacement = () => resolve(this);
            });
          }
          return Reflect.apply(nativeReplace, this, args);
        };
        Object.defineProperty(CSSStyleSheet.prototype, "replace", {
          ...nativeReplaceDescriptor,
          value: fixtureReplace
        });
        globalThis.__websiteRendererNativeDescriptors = {
          setProperty: nativeSetPropertyDescriptor,
          cssRulesGetter: nativeCssRulesDescriptor.get,
          adoptedStyleSheetsGetter: nativeAdoptedStyleSheetsDescriptor.get,
          replaceBaseline: Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "replace"),
          nativeReplace,
          pendingReplacementMarker,
          releasePendingReplacement() {
            if (!releasePendingReplacement) {
              throw new Error("The pending replacement was not started");
            }
            releasePendingReplacement();
          }
        };
        """
        controller.addUserScript(WKUserScript(
            source: descriptorCapture,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        controller.addUserScript(WKUserScript(
            source: bridge,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        for source in [renderer, lease, effect, nativeControl] {
            controller.addUserScript(WKUserScript(
                source: source,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .page
            ))
        }
        for source in [lease, effect, bootstrap] {
            controller.addUserScript(WKUserScript(
                source: source,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: isolatedWorld
            ))
        }
        configuration.userContentController = controller

        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
        webView.navigationDelegate = self
        NSApplication.shared.setActivationPolicy(.accessory)
        webView.loadHTMLString(
            """
            <!doctype html>
            <html><head><meta charset="utf-8">
              <style id="actual-website-style">#actual-target { color: rgb(20, 30, 40); }</style>
            </head><body>
              <p id="target" style="color: rgb(10, 20, 30) !important">Renderer control</p>
              <p id="retained" style="color: rgb(10, 20, 30) !important">Detached owner control</p>
              <p id="actual-target" style="background-color: rgb(250, 250, 250)">Actual renderer control</p>
            </body></html>
            """,
            baseURL: URL(string: "http://localhost/")
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.finish("Timed out waiting for the WebKit control", code: 1)
        }
        NSApplication.shared.run()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "rendererControlReady" || message.name == "rendererNativeControl" else { return }
        guard let body = message.body as? [String: Any] else {
            finish("Unexpected WebKit script message", code: 1)
            return
        }
        if message.name == "rendererNativeControl" {
            if body["stage"] as? String == "bridge-retired" {
                guard body["ok"] as? Bool == true else {
                    finish("Bridge retirement control failed: \(body)", code: 1)
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.webView.evaluateJavaScript(self.bridgeSource, in: nil, in: .page) { installResult in
                        if case .failure(let error) = installResult {
                            self.finish("Host could not install a fresh MAIN-world bridge: \(error)", code: 1)
                            return
                        }
                        self.webView.evaluateJavaScript(
                            "globalThis.continueRendererNativeControl()",
                            in: nil,
                            in: .page
                        ) { continuationResult in
                            if case .failure(let error) = continuationResult {
                                self.finish("Could not resume the bridge lifecycle control: \(error)", code: 1)
                            }
                        }
                    }
                }
                return
            }
            guard body["ok"] as? Bool == true else {
                let output = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                finish("Actual renderer browser control failed: \(output)", code: 1)
                return
            }
            passedControls.insert("native")
            controlResults["native"] = body
            finishWhenControlsPass()
            return
        }
        if body["stage"] as? String == "bootstrap-started" {
            return
        }
        guard body["ok"] as? Bool == true else {
            let detail = (message.body as? [String: Any])?["error"] as? String ?? "renderer output did not become ready"
            finish(detail, code: 1)
            return
        }
        let action = """
        (() => {
          const root = document.documentElement;
          const target = document.getElementById("target");
          const style = target.style;
          const property = "color";
          const rendererValue = style.getPropertyValue(property);
          const rendererPriority = style.getPropertyPriority(property);
          style.setProperty(property, rendererValue, rendererPriority);
          const synchronousOwner = target.getAttribute("data-inline-bridge-owner");
          const teardownWriteValue = "rgb(60, 70, 80)";
          let teardownWriteCount = 0;
          document.addEventListener("website-renderer-output-suspend", () => {
            teardownWriteCount++;
            style.setProperty(property, teardownWriteValue, "important");
          }, {once: true});
          document.dispatchEvent(new Event("website-renderer-inline-style-stop"));
          const teardownWritePreserved = teardownWriteCount === 1 &&
            style.getPropertyValue(property) === teardownWriteValue &&
            style.getPropertyPriority(property) === "important";
          style.setProperty(property, "rgb(70, 80, 90)", "important");
          document.dispatchEvent(new Event("website-renderer-control-disable", {bubbles: true}));
          const retiredWritePreserved = style.getPropertyValue(property) === "rgb(70, 80, 90)" &&
            style.getPropertyPriority(property) === "important";
          return JSON.stringify({
            ready: root.dataset.rendererControlReady === "yes",
            startupError: root.dataset.rendererControlError ?? null,
            asyncOutputComplete: root.dataset.rendererAsyncOutputComplete === "true",
            rendererOutputFeedback: root.dataset.rendererOutputFeedback,
            generatedValue: rendererValue,
            generatedPriority: rendererPriority,
            synchronousOwner,
            disabled: root.dataset.rendererControlDisabled === "true",
            teardownWritePreserved,
            retiredWritePreserved,
            finalValue: style.getPropertyValue(property),
            finalPriority: style.getPropertyPriority(property),
          });
        })()
        """
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.webView.evaluateJavaScript(action) { [weak self] value, error in
                guard let self else { return }
                if let error {
                    self.finish("Page-world control failed: \(error)", code: 1)
                    return
                }
                guard let json = value as? String,
                      let data = json.data(using: .utf8),
                var result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else {
                    self.finish("WebKit returned no control result", code: 1)
                    return
                }

                let generatedValue = result["generatedValue"] as? String ?? ""
                let generatedPriority = result["generatedPriority"] as? String ?? ""
                let finalValue = result["finalValue"] as? String ?? ""
                let finalPriority = result["finalPriority"] as? String ?? ""
                let valid = (result["ready"] as? Bool == true) &&
                    (result["startupError"] is NSNull) &&
                    (result["asyncOutputComplete"] as? Bool == true) &&
                    !generatedValue.isEmpty && generatedValue != "red" &&
                    generatedValue == "rgb(100, 110, 120)" && generatedPriority == "important" &&
                    (result["synchronousOwner"] as? String == "target") &&
                    (result["teardownWritePreserved"] as? Bool == true) &&
                    (result["retiredWritePreserved"] as? Bool == true) &&
                    (result["disabled"] as? Bool == true) &&
                    (result["rendererOutputFeedback"] as? String == "0") &&
                    finalValue == "rgb(70, 80, 90)" && finalPriority == "important"
                let output = (try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                guard valid else {
                    self.finish(output, code: 1)
                    return
                }
                self.webView.evaluateJavaScript(self.bridgeSource, in: nil, in: .page) { installResult in
                    guard case .success = installResult else {
                        self.finish("Host could not install the bridge for detached-owner control", code: 1)
                        return
                    }
                    let detachedAction = """
                    (() => {
                      const retained = document.getElementById("retained");
                      document.dispatchEvent(new Event("website-renderer-control-detached-start"));
                      retained.style.setProperty("color", "rgb(30, 40, 50)", "important");
                      retained.remove();
                      retained.style.setProperty("color", "rgb(70, 80, 90)", "important");
                      return JSON.stringify({detachedOwner: retained.isConnected === false});
                    })()
                    """
                    self.webView.evaluateJavaScript(detachedAction, in: nil, in: .page) { actionResult in
                        guard case .success(let actionValue) = actionResult,
                            let json = actionValue as? String,
                            let data = json.data(using: .utf8),
                            let actionDetails = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                            actionDetails["detachedOwner"] as? Bool == true
                        else {
                            self.finish("Could not run the detached-owner browser action", code: 1)
                            return
                        }
                        result["detachedOwner"] = true
                        self.webView.callAsyncJavaScript(
                            "return JSON.stringify(globalThis.runDetachedLeaseControl())",
                            arguments: [:],
                            in: nil,
                            in: WKContentWorld.world(name: "WebsiteRendererControl")
                        ) { detachedControl in
                            guard case .success(let detachedValue) = detachedControl,
                                let json = detachedValue as? String,
                                let data = json.data(using: .utf8),
                                let detachedResult = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                            else {
                                self.finish("Detached lease restoration did not return a result", code: 1)
                                return
                            }
                            let restoredValue = detachedResult["value"] as? String ?? ""
                            let restoredPriority = detachedResult["priority"] as? String ?? ""
                            let restored = (detachedResult["disposed"] as? Bool == true) &&
                                restoredValue == "rgb(70, 80, 90)" && restoredPriority == "important"
                            guard restored else {
                                let output = (try? JSONSerialization.data(withJSONObject: detachedResult, options: [.sortedKeys]))
                                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                                self.finish("Detached lease restoration failed: \(output)", code: 1)
                                return
                            }
                            result["detachedLeaseDisposed"] = true
                            result["detachedValue"] = restoredValue
                            result["detachedPriority"] = restoredPriority
                            self.passedControls.insert("cross-world")
                            self.controlResults["crossWorld"] = result
                            self.finishWhenControlsPass()
                            self.webView.evaluateJavaScript(self.bridgeSource, in: nil, in: .page) { installResult in
                                guard case .success = installResult else {
                                    self.finish("Host could not install the bridge for actual renderer control", code: 1)
                                    return
                                }
                                self.webView.evaluateJavaScript(
                                    "globalThis.runRendererNativeControl()",
                                    in: nil,
                                    in: .page
                                ) { startResult in
                                    if case .failure(let error) = startResult {
                                        self.finish("Could not start actual renderer browser control: \(error)", code: 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func finishWhenControlsPass() {
        guard passedControls.count == 2 else { return }
        let output = (try? JSONSerialization.data(withJSONObject: controlResults, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        finish(output, code: 0)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish("WebKit content process terminated", code: 1)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish("WebKit navigation failed: \(error)", code: 1)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish("WebKit navigation failed: \(error)", code: 1)
    }

    private func read(_ path: String, from root: URL) -> String {
        do {
            return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        } catch {
            finish("Could not read \(path): \(error)", code: 1)
            return ""
        }
    }

    private func finish(_ message: String, code: Int32) {
        guard !finished else { return }
        finished = true
        print(message)
        NSApplication.shared.stop(nil)
        CFRunLoopStop(CFRunLoopGetMain())
        if code != 0 {
            exit(code)
        }
    }
}

BrowserRuntimeControl().run()
