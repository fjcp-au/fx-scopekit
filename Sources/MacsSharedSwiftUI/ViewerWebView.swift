#if canImport(WebKit)
  import FXLog
  import MacsShared
  import MacsSharedCore
  import Observation
  import SwiftUI
  import WebKit

  /// Answers a viewer's web view: every load of the private scheme comes here, and is
  /// answered from the viewer session (`load`), never from the disk or the network.
  @MainActor
  public final class ViewerSchemeHandler: NSObject, WKURLSchemeHandler {
    public typealias Answer = (data: Data, mediaType: String)

    /// The bytes and media type at a URL of the private scheme; nil when they can't be
    /// had (the load fails).
    public var load: @MainActor (URL) async -> Answer?
    /// The loads still wanted: one the web view stopped must never be answered.
    private var wanted: Set<ObjectIdentifier> = []

    public init(load: @escaping @MainActor (URL) async -> Answer?) {
      self.load = load
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
      guard let url = urlSchemeTask.request.url else {
        urlSchemeTask.didFailWithError(URLError(.badURL))
        return
      }
      let id = ObjectIdentifier(urlSchemeTask)
      wanted.insert(id)
      Task { @MainActor in
        let answer = await self.load(url)
        guard self.wanted.remove(id) != nil else { return }
        guard let answer else {
          urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
          return
        }
        let isText =
          answer.mediaType.hasPrefix("text/") || answer.mediaType.hasSuffix("+xml")
        urlSchemeTask.didReceive(
          URLResponse(
            url: url, mimeType: answer.mediaType, expectedContentLength: answer.data.count,
            textEncodingName: isText ? "utf-8" : nil))
        urlSchemeTask.didReceive(answer.data)
        urlSchemeTask.didFinish()
      }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
      wanted.remove(ObjectIdentifier(urlSchemeTask))
    }
  }

  /// A viewer's web view and its rules (see `ViewerWeb`): JavaScript off, content only
  /// through the private scheme, every other load blocked by a content rule list that
  /// is in place before anything loads, and no data kept.
  ///
  /// `show` loads the document, and loads it again for a new revision with the scroll
  /// position kept. A clicked link never navigates away: it goes to `onLink`.
  @MainActor
  @Observable
  public final class ViewerWebController: NSObject, WKNavigationDelegate {
    @ObservationIgnored public let webView: WKWebView
    /// A link the human clicked that isn't a place in the same page.
    @ObservationIgnored public var onLink: @MainActor (ViewerWeb.Link) -> Void = { _ in }
    /// Called each time a load finishes (tests wait on it).
    @ObservationIgnored public var onLoaded: @MainActor () -> Void = {}
    /// Why nothing shows, when the rules couldn't be put in place or a load failed.
    public private(set) var failure: String?
    /// The page's zoom: 1 is its natural size.
    public private(set) var zoom: CGFloat = 1

    @ObservationIgnored private let handler: ViewerSchemeHandler
    @ObservationIgnored private var rulesReady = false
    @ObservationIgnored private var shown: (document: String, revision: Int)?
    @ObservationIgnored private var waiting: (document: String, revision: Int)?
    @ObservationIgnored private var waitingPlace: ViewerPlace?
    @ObservationIgnored private var scroll: (x: Double, y: Double)?
    @ObservationIgnored private static let log = Logger(category: "viewer-web")
    /// The revision whose reload is still to be done: whichever of the scroll query and
    /// the timer comes first does it, and the other finds it done.
    @ObservationIgnored private var pendingReload: Int?
    @ObservationIgnored private var terminations: (revision: Int, count: Int)?
    /// How long the scroll query may take before the page is reloaded without it.
    @ObservationIgnored public var scrollQueryTimeout: Duration = .seconds(1)
    /// Asks the page where it is scrolled to; nil when it doesn't answer in numbers.
    /// Replaceable, so a test can lose the answer.
    @ObservationIgnored var queryScroll: (@escaping @MainActor ([Double]?) -> Void) -> Void = { _ in }
    /// How many reloads of the shown document it has done (tests count them).
    @ObservationIgnored private(set) var reloads = 0

    public static let zoomRange: ClosedRange<CGFloat> = 0.1...8

    /// - Parameters:
    ///   - rulesDirectory: where the compiled rule list is kept; nil for WebKit's own
    ///     place.
    ///   - load: the bytes and media type at a URL of the private scheme.
    public init(
      rulesDirectory: URL? = nil,
      load: @escaping @MainActor (URL) async -> ViewerSchemeHandler.Answer?
    ) {
      handler = ViewerSchemeHandler(load: load)
      let configuration = WKWebViewConfiguration()
      configuration.defaultWebpagePreferences.allowsContentJavaScript = false
      configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
      configuration.websiteDataStore = .nonPersistent()
      configuration.setURLSchemeHandler(handler, forURLScheme: ViewerWeb.scheme)
      webView = WKWebView(frame: .zero, configuration: configuration)
      super.init()
      webView.navigationDelegate = self
      webView.allowsBackForwardNavigationGestures = false
      // Diagrams are drawn for white: the page is light whatever the app wears.
      #if canImport(AppKit)
        webView.appearance = NSAppearance(named: .aqua)
        webView.underPageBackgroundColor = .white
        webView.allowsMagnification = true
      #elseif canImport(UIKit)
        webView.overrideUserInterfaceStyle = .light
        webView.underPageBackgroundColor = .white
      #endif
      queryScroll = { [weak self] answer in
        self?.webView.evaluateJavaScript("[window.scrollX, window.scrollY]") { result, _ in
          MainActor.assumeIsolated { answer(result as? [Double]) }
        }
      }
      installRules(in: rulesDirectory)
    }

    private func installRules(in directory: URL?) {
      let store = directory.flatMap { WKContentRuleListStore(url: $0) } ?? .default()
      guard let store else {
        failure = "The web view's rules couldn't be stored."
        return
      }
      store.compileContentRuleList(
        forIdentifier: ViewerWeb.blockRulesName, encodedContentRuleList: ViewerWeb.blockRules
      ) { [weak self] list, error in
        // WebKit calls back on the main thread.
        MainActor.assumeIsolated {
          guard let self else { return }
          guard let list else {
            // No rules, no page: nothing loads without them.
            self.failure =
              "The web view's rules couldn't be put in place: "
              + (error?.localizedDescription ?? "unknown error")
            return
          }
          self.webView.configuration.userContentController.add(list)
          self.rulesReady = true
          if let waiting = self.waiting {
            self.waiting = nil
            let place = self.waitingPlace
            self.waitingPlace = nil
            self.show(document: waiting.document, revision: waiting.revision, restoring: place)
          }
        }
      }
    }

    /// Shows the document at `document` (relative to its microspace's root): loads it,
    /// or, for a new `revision` of the one showing, loads it again where it was.
    ///
    /// - Parameter place: where the document was left (from `currentPlace()`, kept by the
    ///   app): restored, scroll and zoom, when the document is first loaded; the page clamps
    ///   a scroll past its end. Ignored for a new revision of the document showing.
    public func show(document: String, revision: Int, restoring place: ViewerPlace? = nil) {
      guard rulesReady else {
        waiting = (document, revision)
        waitingPlace = place
        return
      }
      if let shown, shown.document == document {
        guard shown.revision != revision else { return }
        self.shown = (document, revision)
        pendingReload = revision
        queryScroll { [weak self] at in
          guard let self, pendingReload == revision else { return }
          if let at, at.count == 2 { scroll = (at[0], at[1]) }
          reload(revision)
        }
        // A scroll query the page never answers must not hold the reload back.
        let timeout = scrollQueryTimeout
        Task { @MainActor [weak self] in
          try? await Task.sleep(for: timeout)
          self?.reload(revision)
        }
        return
      }
      shown = (document, revision)
      // Another document's death count and unfinished reload are not this one's.
      terminations = nil
      pendingReload = nil
      scroll = place.map { ($0.x, $0.y) }
      if let place { setZoom(CGFloat(place.zoom)) }
      failure = nil
      webView.load(URLRequest(url: ViewerWeb.url(ofDocument: document)))
    }

    private func reload(_ revision: Int) {
      guard pendingReload == revision else { return }
      pendingReload = nil
      reloads += 1
      Self.log.debug("reload revision \(revision)")
      webView.reloadFromOrigin()
    }

    /// Where the page is now (its scroll and zoom), for the app to keep when the view goes
    /// away; nil when no document shows or the page doesn't answer.
    public func currentPlace() async -> ViewerPlace? {
      guard shown != nil else { return nil }
      let zoom = Double(self.zoom)
      return await withCheckedContinuation { continuation in
        webView.evaluateJavaScript("[window.scrollX, window.scrollY]") { result, _ in
          // A bridge may hand whole numbers back as `Int`s, so read through `NSNumber`.
          guard let at = (result as? [NSNumber])?.map(\.doubleValue), at.count == 2 else {
            continuation.resume(returning: nil)
            return
          }
          continuation.resume(returning: ViewerPlace(x: at[0], y: at[1], zoom: zoom))
        }
      }
    }

    // MARK: Zoom

    public func setZoom(_ zoom: CGFloat) {
      let clamped = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
      self.zoom = clamped
      webView.pageZoom = clamped
    }

    /// Sizes an SVG document to the view (a page that isn't one goes to its natural
    /// size): asked of the page by the app's own script, which `allowsContentJavaScript`
    /// doesn't stop.
    public func zoomToFit() {
      let script = """
        (function () {
          var e = document.documentElement;
          if (!e || e.localName !== 'svg') { return null; }
          var r = e.getBoundingClientRect();
          return [r.width, r.height];
        })()
        """
      webView.evaluateJavaScript(script) { [weak self] result, _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          guard let size = result as? [Double], size.count == 2, size[0] > 0, size[1] > 0
          else {
            self.setZoom(1)
            return
          }
          let bounds = self.webView.bounds.size
          guard bounds.width > 0, bounds.height > 0 else { return }
          self.setZoom(min(bounds.width / size[0], bounds.height / size[1]))
        }
      }
    }

    // MARK: WKNavigationDelegate

    public func webView(
      _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
      guard let url = navigationAction.request.url, let document = shown?.document else {
        return .cancel
      }
      if navigationAction.navigationType == .linkActivated {
        let link = ViewerWeb.link(to: url, document: document)
        if link == .anchor { return .allow }
        onLink(link)
        return .cancel
      }
      // Nothing else leaves the document: the top frame shows only it, and a frame
      // inside it only the private scheme's files.
      let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
      switch ViewerWeb.target(of: url, document: document) {
      case .document: return .allow
      case .resource: return isMainFrame ? .cancel : .allow
      case nil: return url.scheme == "about" || url.scheme == "data" ? .allow : .cancel
      }
    }

    /// The web view's process died: the page is blank for good unless it is loaded
    /// again. Once per revision; a second death in the same one says so and stops.
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      guard let shown else { return }
      let count = terminations?.revision == shown.revision ? (terminations?.count ?? 0) + 1 : 1
      terminations = (shown.revision, count)
      guard count == 1 else {
        Self.log.error("web process ended again at revision \(shown.revision) of \(shown.document)")
        failure = "The web view stopped again; close the panel and open the file again."
        return
      }
      Self.log.info("web process ended at revision \(shown.revision) of \(shown.document): reloading")
      reloads += 1
      webView.reload()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      failure = nil
      if let scroll {
        self.scroll = nil
        webView.evaluateJavaScript("window.scrollTo(\(scroll.x), \(scroll.y))") { _, _ in }
      }
      onLoaded()
    }

    public func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: any Error
    ) {
      failed(error)
    }

    public func webView(
      _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
    ) {
      failed(error)
    }

    private func failed(_ error: any Error) {
      // A load the delegate itself turned down (a link handed on) isn't a failure.
      let code = (error as NSError).code
      if (error as NSError).domain == "WebKitErrorDomain", code == 102 { return }
      if (error as? URLError)?.code == .cancelled { return }
      failure = error.localizedDescription
    }
  }

  /// The controller's web view, in SwiftUI.
  public struct ViewerWebView {
    let controller: ViewerWebController

    public init(controller: ViewerWebController) {
      self.controller = controller
    }
  }

  #if canImport(AppKit)
    extension ViewerWebView: NSViewRepresentable {
      public func makeNSView(context: Context) -> WKWebView { controller.webView }
      public func updateNSView(_ view: WKWebView, context: Context) {}
    }
  #elseif canImport(UIKit)
    extension ViewerWebView: UIViewRepresentable {
      public func makeUIView(context: Context) -> WKWebView { controller.webView }
      public func updateUIView(_ view: WKWebView, context: Context) {}
    }
  #endif
#endif
