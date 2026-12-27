import Foundation
import MacsSharedCore
import QuartzCore

#if os(macOS)
  import AppKit

  /// A row's icon as a Mac view: 14, 16 or 18 pt, set by the host (row icons design, 30 Nov
  /// 2026). It takes its colours from its own appearance, and Reduce Motion from the system.
  public final class RowIconView: NSView {
    public let icon = RowIconLayer()
    private let side: CGFloat

    public var look: RowIconLook {
      get { icon.look }
      set { icon.look = newValue }
    }

    /// A selected row in a focused window: the icon draws white.
    public var selected: Bool {
      get { icon.selected }
      set { icon.selected = newValue }
    }

    /// Holds the icon still, as under Reduce Motion (UI tests).
    public var still: Bool {
      get { icon.still }
      set { icon.still = newValue }
    }

    public func kick(at time: Double = RowIconLayer.clock()) { icon.kick(at: time) }

    public func reset(look: RowIconLook, lastKick: Double? = nil) {
      icon.reset(look: look, lastKick: lastKick)
    }

    public init(size: CGFloat = 16) {
      side = size
      super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
      wantsLayer = true
      layer?.addSublayer(icon)
      icon.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      NotificationCenter.default.addObserver(
        self, selector: #selector(accentChanged),
        name: NSColor.systemColorsDidChangeNotification, object: nil)
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(motionChanged),
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func accentChanged(_ note: Notification) { applyColors() }

    @objc private func motionChanged(_ note: Notification) {
      icon.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public required init?(coder: NSCoder) { nil }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    /// The row's background, which the palette's colours are flattened over (so a symbol image
    /// doesn't apply their alpha twice); nil leaves them as they are.
    public var background: RowIconColor? {
      didSet { applyColors() }
    }

    public override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      icon.bounds = CGRect(origin: .zero, size: bounds.size)
      icon.position = CGPoint(x: bounds.midX, y: bounds.midY)
      icon.contentsScale = window?.backingScaleFactor ?? 2
      CATransaction.commit()
      applyColors()
    }

    public override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      applyColors()
    }

    public override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
      if let window {
        NotificationCenter.default.addObserver(
          self, selector: #selector(occlusionChanged),
          name: NSWindow.didChangeOcclusionStateNotification, object: window)
      }
      refreshVisible()
    }

    public override func viewDidHide() {
      super.viewDidHide()
      refreshVisible()
    }

    public override func viewDidUnhide() {
      super.viewDidUnhide()
      refreshVisible()
    }

    @objc private func occlusionChanged(_ note: Notification) { refreshVisible() }

    private func refreshVisible() {
      let onScreen = window?.occlusionState.contains(.visible) ?? false
      icon.visible = onScreen && !isHiddenOrHasHiddenAncestor
    }

    private func applyColors() {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        icon.palette = RowIconPalette.current(over: background)
      }
    }

    deinit {
      NotificationCenter.default.removeObserver(self)
      NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
  }

#else
  import UIKit

  /// A row's icon as an iOS view (row icons design, 30 Nov 2026).
  public final class RowIconView: UIView {
    public let icon = RowIconLayer()
    private let side: CGFloat

    public var look: RowIconLook {
      get { icon.look }
      set { icon.look = newValue }
    }

    public var selected: Bool {
      get { icon.selected }
      set { icon.selected = newValue }
    }

    public var still: Bool {
      get { icon.still }
      set { icon.still = newValue }
    }

    public func kick(at time: Double = RowIconLayer.clock()) { icon.kick(at: time) }

    public func reset(look: RowIconLook, lastKick: Double? = nil) {
      icon.reset(look: look, lastKick: lastKick)
    }

    public init(size: CGFloat = 16) {
      side = size
      super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
      layer.addSublayer(icon)
      icon.reduceMotion = UIAccessibility.isReduceMotionEnabled
      registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
        (view: RowIconView, _) in view.applyColors()
      }
      NotificationCenter.default.addObserver(
        self, selector: #selector(motionChanged),
        name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    @objc private func motionChanged(_ note: Notification) {
      icon.reduceMotion = UIAccessibility.isReduceMotionEnabled
    }

    public required init?(coder: NSCoder) { nil }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// The row's background, which the palette's colours are flattened over; nil leaves them
    /// as they are.
    public var background: RowIconColor? {
      didSet { applyColors() }
    }

    public override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    public override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      icon.bounds = CGRect(origin: .zero, size: bounds.size)
      icon.position = CGPoint(x: bounds.midX, y: bounds.midY)
      icon.contentsScale = traitCollection.displayScale
      CATransaction.commit()
      applyColors()
    }

    public override func didMoveToWindow() {
      super.didMoveToWindow()
      icon.visible = window != nil
    }

    private func applyColors() {
      traitCollection.performAsCurrent {
        icon.palette = RowIconPalette.current(over: background)
      }
    }
  }

#endif
