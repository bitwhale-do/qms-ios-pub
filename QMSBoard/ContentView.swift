import SwiftUI
import WebKit
import WidgetKit

struct ContentView: View {
    var body: some View {
        WebViewContainer()
            .ignoresSafeArea(edges: .bottom)
            .onAppear {
                WidgetCenter.shared.reloadAllTimelines()
            }
    }
}

struct WebViewContainer: UIViewRepresentable {
    private let pageURL = URL(string: "https://qms.gold/m.html")!
    private let defaultAccount = "diandian-okx-real"

    // m.html builds the account list asynchronously (2s poll). Observe the DOM
    // and select the default account exactly once, without modifying the server page.
    private var selectAccountJS: String {
        """
        (function () {
          var done = false;
          function pick() {
            if (done) return;
            var items = document.querySelectorAll('.acc-item');
            for (var i = 0; i < items.length; i++) {
              if ((items[i].textContent || '').indexOf('\(defaultAccount)') >= 0) {
                items[i].click();
                done = true;
                break;
              }
            }
          }
          var timer = setInterval(function () {
            pick();
            if (done) clearInterval(timer);
          }, 800);
          var observer = new MutationObserver(function () {
            pick();
            if (done) observer.disconnect();
          });
          observer.observe(document.documentElement, { childList: true, subtree: true });
          document.addEventListener('DOMContentLoaded', pick);
        })();
        """
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let script = WKUserScript(source: selectAccountJS,
                                  injectionTime: .atDocumentStart,
                                  forMainFrameOnly: true)
        config.userContentController.addUserScript(script)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.backgroundColor = UIColor(red: 0.031, green: 0.047, blue: 0.071, alpha: 1)
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        let request = URLRequest(url: pageURL,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        webView.load(request)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
