import UIKit
import WebKit

@main
final class Probe: UIResponder, UIApplicationDelegate, WKNavigationDelegate {
    var window: UIWindow?
    let browser = WKWebView()
    let targets = ["https://clock.aeliasz.com/", "https://foldtime.aeliasz.com/",
                   "https://modus.aeliasz.com/?demo=framed", "https://modus.aeliasz.com/?demo=background"]
    var index = 0
    var completed: [[String: Any]] = []
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let controller = UIViewController()
        controller.view = browser
        let display = UIWindow(frame: UIScreen.main.bounds)
        display.rootViewController = controller
        display.makeKeyAndVisible()
        window = display
        browser.navigationDelegate = self
        loadPage()
        return true
    }
    func loadPage() { browser.load(URLRequest(url:URL(string:targets[index])!)) }
    func finish(_ ok: Bool, _ message: String) {
        let result: [String:Any] = ["ok":ok, "message":message, "results":completed,
                                    "os":UIDevice.current.systemVersion, "device":UIDevice.current.name]
        if let data = try? JSONSerialization.data(withJSONObject:result, options:.prettyPrinted) {
            try? data.write(to:documents.appendingPathComponent("result.json"), options:.atomic)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard browser.url?.host == URL(string:targets[index])?.host else { finish(false,"Unexpected destination"); return }
        do {
            let script = try String(contentsOf:Bundle.main.url(forResource:"web-checks",withExtension:"js")!, encoding:.utf8)
            browser.evaluateJavaScript(script) { _,error in
                if let error = error { self.finish(false,error.localizedDescription); return }
                self.poll(0)
            }
        } catch { finish(false,error.localizedDescription) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false,error.localizedDescription) }
    func poll(_ attempt: Int) {
        if attempt >= 200 { finish(false, "Timed out on "+targets[index]); return }
        browser.evaluateJavaScript("window.deviceCheck || null") { result, error in
            if let error = error { self.finish(false,error.localizedDescription); return }
            guard var data = result as? [String:Any] else {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { self.poll(attempt+1) }; return
            }
            data["page"] = self.targets[self.index]
            self.completed.append(data)
            guard data["ok"] as? Bool == true else { self.finish(false,"Web checks failed"); return }
            self.index += 1
            if self.index == self.targets.count { self.finish(true,"All four public pages passed") }
            else { self.loadPage() }
        }
    }
}
