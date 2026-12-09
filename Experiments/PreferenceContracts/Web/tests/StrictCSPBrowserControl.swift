import AppKit
import Foundation
import WebKit

final class StrictCSPBrowserControl: NSObject, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var finished = false
    private var initialCSS: String?
    private var adoptedRenderedColor: String?
    private var adoptedRulesBeforeExtraReplacement: [String] = []
    private var pendingPageEvaluations = 0
    private var pendingRefreshFailure: (String, Int32)?
    private var pageEvaluationResult: String?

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
        <div class="adopted-extra">Additional adopted stylesheet target</div>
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
        if pendingRefreshFailure != nil {
            return
        }
        guard let sequence = result["sequence"] as? Int,
              let css = result["generatedCSS"] as? String,
              result["activeAppearance"] as? String == "dark",
              result["activeRendererEnabled"] as? Bool == true,
              let site = result["site"] as? [String: Any],
              site["siteSheetEnabled"] as? Bool == true else {
            finish("The receiver did not refresh and sample the active page appearance: \(result)", code: 1)
            return
        }
        let adoptedSheetCount = site["adoptedSheetCount"] as? Int ?? -1
        let adoptedRules = site["adoptedRules"] as? [String] ?? []
        let pageAdoptedSample = site["pageAdoptedSample"] as? String ?? "missing"
        print("Strict-CSP refresh \(sequence): renderer selection=\(result["sheetCount"] ?? "missing"), adopted sheets=\(adoptedSheetCount), rules=\(adoptedRules.joined(separator: " | ")), page sample=\(pageAdoptedSample)")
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
            const adopted = document.adoptedStyleSheets;
            window.__strictCSPBaseAdoptedLength = adopted.length;
            window.__strictCSCRetainedAdoptedList = adopted;
            window.__strictCSPAdoptedTargetSheet = new CSSStyleSheet();
            document.adoptedStyleSheets = [...adopted, window.__strictCSPAdoptedTargetSheet];
            })();
            """)
        case 2:
            adoptedRenderedColor = result["adoptedRendererColor"] as? String ?? "missing"
            evaluatePage("""
            (() => {
            window.__strictCSPAdoptedTargetSheet.replaceSync(".adopted-target { color: rgb(10, 20, 30); background-color: rgb(250, 250, 250); }");
            const sample = JSON.stringify({
                adoptedCount: document.adoptedStyleSheets.length,
                targetRules: Array.from(window.__strictCSPAdoptedTargetSheet.cssRules, (rule) => rule.cssText),
                targetColor: getComputedStyle(document.querySelector(".adopted-target")).color,
            });
            document.documentElement.setAttribute("data-strict-csp-page-sample", sample);
            return sample;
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
                let message = "The adopted-sheet rule edit did not refresh selected output (sequence=\(sequence), sheetCount=\(sheetCount), selected=\(selectedAdoptedSheet), websiteColor=\(websiteColor), rendererColor=\(rendererColor), previousColor=\(adoptedRenderedColor ?? "missing"), pageSample=\(pageEvaluationResult ?? "missing"))"
                if pendingPageEvaluations > 0 {
                    pendingRefreshFailure = (message, 1)
                } else {
                    finish(message, code: 1)
                }
                return
            }
            evaluatePage("""
            (() => {
            const extraSheet = new CSSStyleSheet();
            window.__strictCSPExtraAdoptedSheet = extraSheet;
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, extraSheet];
            })();
            """)
        case 4:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let adoptedRules = site["adoptedRules"] as? [String] ?? []
            adoptedRulesBeforeExtraReplacement = adoptedRules
            let hasTargetRule = adoptedRules.contains(where: { $0.contains(".adopted-target") })
            let hasExtraRule = adoptedRules.contains(where: { $0.contains(".adopted-extra") })
            guard result["sheetCount"] as? Int == 0,
                  hasTargetRule,
                  !hasExtraRule else {
                finish("The second adopted-sheet index write did not refresh the receiver (sequence=\(sequence), sheetCount=\(sheetCount), targetRule=\(hasTargetRule), extraRule=\(hasExtraRule))", code: 1)
                return
            }
            evaluatePage("""
            void window.__strictCSPExtraAdoptedSheet.replace(".adopted-extra { color: rgb(60, 70, 80); }");
            """)
        case 5:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let adoptedRules = site["adoptedRules"] as? [String] ?? []
            let generatedExtraRule = adoptedRules.contains {
                $0.contains(".adopted-extra") && $0.contains("var(--darkreader-")
            }
            let generatedExtraRuleWasAbsent = !adoptedRulesBeforeExtraReplacement.contains {
                $0.contains(".adopted-extra") && $0.contains("var(--darkreader-")
            }
            guard result["sheetCount"] as? Int == 1,
                  generatedExtraRuleWasAbsent,
                  generatedExtraRule else {
                finish("The replaced adopted sheet did not refresh generated output (sequence=\(sequence), sheetCount=\(sheetCount), generatedExtraRuleWasAbsent=\(generatedExtraRuleWasAbsent), generatedExtraRule=\(generatedExtraRule))", code: 1)
                return
            }
            evaluatePage("""
            document.adoptedStyleSheets = Array.from(document.adoptedStyleSheets)
                .slice(0, window.__strictCSPBaseAdoptedLength + 1);
            """)
        case 6:
            let sheetCount = result["sheetCount"] as? Int ?? -1
            let websiteColor = result["adoptedWebsiteColor"] as? String ?? "missing"
            let rendererColor = result["adoptedRendererColor"] as? String ?? "missing"
            let adoptedRules = site["adoptedRules"] as? [String] ?? []
            let hasTargetRule = adoptedRules.contains(where: { $0.contains(".adopted-target") })
            let extraRuleRemoved = !adoptedRules.contains(where: { $0.contains(".adopted-extra") })
            let hasTargetRendererRule = adoptedRules.contains {
                $0.contains(".adopted-target") && $0.contains("var(--darkreader-")
            }
            let hasExtraRendererRule = adoptedRules.contains {
                $0.contains(".adopted-extra") && $0.contains("var(--darkreader-")
            }
            guard result["sheetCount"] as? Int == 0,
                  rendererColor != websiteColor,
                  hasTargetRule,
                  hasTargetRendererRule,
                  !hasExtraRendererRule,
                  extraRuleRemoved else {
                finish("The adopted-list length write did not refresh renderer output (sequence=\(sequence), sheetCount=\(sheetCount), websiteColor=\(websiteColor), rendererColor=\(rendererColor), targetRule=\(hasTargetRule), targetRendererRule=\(hasTargetRendererRule), extraRendererRule=\(hasExtraRendererRule), extraRuleRemoved=\(extraRuleRemoved))", code: 1)
                return
            }
        default:
            finish("The strict-CSP control observed an unexpected refresh count: \(sequence)", code: 1)
        }
    }

    private func handleCompletion(_ result: [String: Any]) {
        if pendingRefreshFailure != nil {
            return
        }
        guard result["initialAppearance"] as? String == "light",
              result["activeAppearance"] as? String == "dark",
              result["activeRendererEnabled"] as? Bool == true,
              result["activeApplications"] as? Int == 1,
              result["ordinaryCSSUpdated"] as? Bool == true,
              result["adoptedListCSSUpdated"] as? Bool == true,
              result["adoptedRuleCSSUpdated"] as? Bool == true,
              result["adoptedLengthRemovalUpdated"] as? Bool == true,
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
              adoptedRules.count == 1,
              adoptedRules[0].contains(".adopted-target") else {
            finish("Strict-CSP browser results did not meet the renderer, receiver and website-state criteria: \(result)", code: 1)
            return
        }
        finish("Strict-CSP WKWebView receiver and renderer control passed", code: 0)
    }

    private func evaluatePage(_ source: String) {
        pendingPageEvaluations += 1
        webView.evaluateJavaScript(source, in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            self.pendingPageEvaluations -= 1
            switch result {
            case .failure(let error):
                self.finish("Strict-CSP page mutation failed: \(error)", code: 1)
            case .success(let value):
                print("Strict-CSP page evaluation returned: \(String(describing: value))")
                if let sample = value as? String {
                    self.pageEvaluationResult = sample
                }
                if self.pendingPageEvaluations == 0, let (message, code) = self.pendingRefreshFailure {
                    self.finish(message, code: code)
                }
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
