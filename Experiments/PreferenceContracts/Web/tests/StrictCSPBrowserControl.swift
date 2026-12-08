import AppKit
import Foundation
import WebKit

final class StrictCSPBrowserControl: NSObject, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var finished = false
    private var initialCSS: String?
    private var adoptedRenderedColor: String?

    func run(rendererPath: String, integrationPath: String, bridgePath: String) throws {
        let renderer = try String(contentsOfFile: rendererPath, encoding: .utf8)
        let integration = try String(contentsOfFile: integrationPath, encoding: .utf8)
        let bridge = try String(contentsOfFile: bridgePath, encoding: .utf8)
        let fixtureRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("renderer-strict-csp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }

        let htmlURL = fixtureRoot.appendingPathComponent("index.html")
        try """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'self' 'unsafe-inline'; base-uri 'none'; connect-src 'none'; object-src 'none'">
        <style id="site-css">
        :root { color-scheme: light; background-color: rgb(250, 250, 250); }
        body { color: rgb(22, 22, 22); }
        .ordinary-target { color: rgb(18, 52, 86); background-color: rgb(248, 248, 248); }
        </style>
        </head><body><div class="ordinary-target">Ordinary stylesheet target</div>
        <div class="adopted-target">Adopted stylesheet target</div>
        <script>document.body.dataset.inlinePageRan = "true";</script>
        </body></html>
        """.write(to: htmlURL, atomically: true, encoding: .utf8)

        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.add(self, contentWorld: .defaultClient, name: "strictCSPResult")
        controller.addUserScript(WKUserScript(
            source: bridge,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        let startControl = """
        if (document.readyState === "loading") {
          document.addEventListener("DOMContentLoaded", () => StrictCSPIntegration.start(), {once: true});
        } else {
          StrictCSPIntegration.start();
        }
        """
        controller.addUserScript(WKUserScript(
            source: renderer + "\n" + integration + "\n" + startControl,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        configuration.userContentController = controller
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
        NSApplication.shared.setActivationPolicy(.accessory)
        webView.loadFileURL(htmlURL, allowingReadAccessTo: fixtureRoot)

        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.finish("Timed out waiting for the strict-CSP WebKit control", code: 1)
        }
        NSApplication.shared.run()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let result = message.body as? [String: Any], let type = result["type"] as? String else {
            finish("The strict-CSP control returned an invalid result", code: 1)
            return
        }
        if type == "error" {
            finish("The strict-CSP control failed: \(result["error"] ?? "unknown error")", code: 1)
            return
        }
        switch type {
        case "ready":
            guard initialCSS == nil,
                  result["initialAppearance"] as? String == "light",
                  result["activeRendererEnabled"] as? Bool == true,
                  result["activeApplications"] as? Int == 1,
                  let css = result["initialCSS"] as? String,
                  !css.isEmpty,
                  let site = result["site"] as? [String: Any],
                  site["siteSheetPresent"] as? Bool == true,
                  site["siteSheetEnabled"] as? Bool == true,
                  site["pageScriptBlocked"] as? Bool == true,
                  (site["csp"] as? String)?.contains("script-src 'none'") == true else {
                finish("Strict-CSP initialization did not start an active renderer over the site stylesheet: \(result)", code: 1)
                return
            }
            initialCSS = css
            evaluatePage("""
            (() => {
            const sheet = document.getElementById("site-css").sheet;
            sheet.insertRule(":root { color-scheme: dark; background-color: rgb(18, 18, 18); }", sheet.cssRules.length);
            sheet.insertRule(".ordinary-target { color: rgb(210, 30, 90); background-color: rgb(238, 238, 238); }", sheet.cssRules.length);
            })();
            """)
        case "refresh":
            handleRefresh(result)
        case "complete":
            handleCompletion(result)
        default:
            finish("The strict-CSP control returned an unexpected phase: \(type)", code: 1)
        }
    }

    private func handleRefresh(_ result: [String: Any]) {
        guard let sequence = result["sequence"] as? Int,
              let css = result["generatedCSS"] as? String,
              result["activeAppearance"] as? String == "dark",
              result["activeRendererEnabled"] as? Bool == true,
              let site = result["site"] as? [String: Any],
              site["siteSheetEnabled"] as? Bool == true else {
            finish("The receiver did not refresh and sample the active page appearance: \(result)", code: 1)
            return
        }
        switch sequence {
        case 1:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let cssChanged = css != initialCSS
            let siteRules = site["siteRules"] as? [String] ?? []
            let hasDarkRule = siteRules.contains(where: { $0.contains("color-scheme: dark") })
            let hasOrdinaryRule = siteRules.contains(where: { $0.contains(".ordinary-target") })
            guard result["sheetCount"] as? Int == 1,
                  result["selectedSiteSheet"] as? Bool == true,
                  cssChanged,
                  hasDarkRule,
                  hasOrdinaryRule else {
                finish("The ordinary stylesheet edit did not reach incremental renderer refresh (sequence=\(sequence), sheetCount=\(sheetCount), selected=\(result["selectedSiteSheet"] ?? "missing"), cssChanged=\(cssChanged), darkRule=\(hasDarkRule), targetRule=\(hasOrdinaryRule))", code: 1)
                return
            }
            evaluatePage("""
            (() => {
            const sheet = new CSSStyleSheet();
            sheet.replaceSync(".adopted-target { color: rgb(10, 20, 30); background-color: rgb(250, 250, 250); }");
            document.adoptedStyleSheets.push(sheet);
            })();
            """)
        case 2:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let websiteColor = result["adoptedWebsiteColor"] as? String ?? "missing"
            let rendererColor = result["adoptedRendererColor"] as? String ?? "missing"
            let adoptedRules = site["adoptedRules"] as? [String] ?? []
            let rulePresent = adoptedRules.contains(where: { $0.contains(".adopted-target") })
            guard result["sheetCount"] as? Int == 0,
                  rendererColor != websiteColor,
                  rulePresent else {
                finish("The adopted-sheet list edit did not refresh renderer output (sequence=\(sequence), sheetCount=\(sheetCount), websiteColor=\(websiteColor), rendererColor=\(rendererColor), rulePresent=\(rulePresent))", code: 1)
                return
            }
            adoptedRenderedColor = rendererColor
            evaluatePage("""
            (() => {
            const sheet = Array.from(document.adoptedStyleSheets).find((candidate) =>
              Array.from(candidate.cssRules).some((rule) => rule.cssText.includes(".adopted-target"))
            );
            sheet.insertRule(".adopted-target { color: rgb(220, 40, 20); }", sheet.cssRules.length);
            })();
            """)
        case 3:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let selectedAdoptedSheet = result["selectedAdoptedSheet"] as? Bool ?? false
            let websiteColor = result["adoptedWebsiteColor"] as? String ?? "missing"
            let rendererColor = result["adoptedRendererColor"] as? String ?? "missing"
            guard result["sheetCount"] as? Int == 1,
                  selectedAdoptedSheet,
                  rendererColor != websiteColor,
                  rendererColor != adoptedRenderedColor else {
                finish("The adopted-sheet rule edit did not refresh selected output (sequence=\(sequence), sheetCount=\(sheetCount), selected=\(selectedAdoptedSheet), websiteColor=\(websiteColor), rendererColor=\(rendererColor), previousColor=\(adoptedRenderedColor ?? "missing"))", code: 1)
                return
            }
        default:
            finish("The strict-CSP control observed an unexpected refresh count: \(sequence)", code: 1)
        }
    }

    private func handleCompletion(_ result: [String: Any]) {
        guard result["initialAppearance"] as? String == "light",
              result["activeAppearance"] as? String == "dark",
              result["activeRendererEnabled"] as? Bool == true,
              result["activeApplications"] as? Int == 1,
              result["ordinaryCSSUpdated"] as? Bool == true,
              result["adoptedListCSSUpdated"] as? Bool == true,
              result["adoptedRuleCSSUpdated"] as? Bool == true,
              result["rendererDisabledAfterDispose"] as? Bool == true,
              result["preservedDecisionAccepted"] as? Bool == true,
              result["preservedAppearance"] as? String == "dark",
              result["preservedApplications"] as? Int == 0,
              result["siteSheetPresent"] as? Bool == true,
              result["siteSheetEnabled"] as? Bool == true,
              result["retainedAdoptedSheet"] as? Bool == true,
              result["pageScriptBlocked"] as? Bool == true,
              let rules = result["siteRules"] as? [String],
              rules.contains(where: { $0.contains("color-scheme: dark") }),
              rules.contains(where: { $0.contains(".ordinary-target") }),
              let adoptedRules = result["adoptedRules"] as? [String],
              adoptedRules.count == 2 else {
            finish("Strict-CSP browser results did not meet the renderer, receiver and website-state criteria: \(result)", code: 1)
            return
        }
        finish("Strict-CSP WKWebView receiver and renderer control passed", code: 0)
    }

    private func evaluatePage(_ source: String) {
        webView.evaluateJavaScript(source, in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            if case let .failure(error) = result {
                self.finish("Strict-CSP page mutation failed: \(error)", code: 1)
            }
        }
    }

    private func finish(_ message: String, code: Int32) {
        guard !finished else { return }
        finished = true
        print(message)
        NSApplication.shared.terminate(nil)
        exit(code)
    }
}

guard CommandLine.arguments.count == 4 else {
    fputs("Usage: StrictCSPBrowserControl.swift <renderer> <integration> <bridge>\n", stderr)
    exit(2)
}
try StrictCSPBrowserControl().run(
    rendererPath: CommandLine.arguments[1],
    integrationPath: CommandLine.arguments[2],
    bridgePath: CommandLine.arguments[3]
)
