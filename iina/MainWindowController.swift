//
//  MainWindowController.swift
//  iina
//
//  Created by lhc on 8/7/16.
//  Copyright © 2016 lhc. All rights reserved.
//

import Cocoa
import Mustache
import WebKit

fileprivate let InteractiveModeBottomViewHeight: CGFloat = 60

fileprivate let UIAnimationDuration = 0.25
fileprivate let OSDAnimationDuration = 0.5
fileprivate let CropAnimationDuration = 0.2

fileprivate extension NSStackView.VisibilityPriority {
  static let detachEarly = NSStackView.VisibilityPriority(rawValue: 850)
  static let detachEarlier = NSStackView.VisibilityPriority(rawValue: 800)
  static let detachEarliest = NSStackView.VisibilityPriority(rawValue: 750)
}

// The minimum distance that the user must drag before their click or tap gesture is interpreted as a drag gesture:
fileprivate let minimumInitialDragDistance: CGFloat = 3.0

fileprivate let layoutSides: [NSLayoutConstraint.Attribute] = [.top, .bottom, .leading, .trailing]

class MainWindowController: PlayerWindowController {

  override var windowNibName: NSNib.Name {
    return NSNib.Name("MainWindowController")
  }

  /** For Force Touch. */
  let minimumPressDuration: TimeInterval = 0.5

  // MARK: - Objects, Views

  override var videoView: VideoView {
    return _videoView
  }

  lazy private var _videoView: VideoView = VideoView(frame: window!.contentView!.bounds, player: player)

  /// Owns the sidebar panels, view controllers, and show/hide/resize logic.
  lazy var sidebars = SidebarController(mainWindow: self)

  private lazy var magnificationGestureRecognizer: NSMagnificationGestureRecognizer = {
    return NSMagnificationGestureRecognizer(target: self, action: #selector(MainWindowController.handleMagnifyGesture(recognizer:)))
  }()

  /// For auto hiding UI after a timeout.
  var hideControlTimer: Timer?
  var hideOSDTimer: Timer?

  /// For blacking out other screens.
  var screens: [NSScreen] = []
  var blackWindows: [NSWindow] = []
  var cachedScreens: [NSScreen] = []

  /// For hiding camera housing only in legacy full screen.
  var cameraHousingWindow: NSWindow?

  lazy var rotation: Int = {
    return player.mpv.getInt(MPVProperty.videoParamsRotate)
  }()


  var videoViewContainer: NSView!
  var titleBarView: Titlebar!
  var titleBarHeightConstraint: NSLayoutConstraint!
  var oscBottomView: OSCBottomView!
  var oscFloatingView: OSCFloatingView!

  var currentControlBar: NSView?

  var oscPlayControlView: NSStackView!
  var oscPlayControlMiddleView: NSStackView!
  var leftArrowButton: NSButton!
  var rightArrowButton: NSButton!
  var oscSpeedLabelLeftContainer: NSView!
  var oscSpeedLabelRightContainer: NSView!
  var oscSpeedLabelLeft: NSTextField!
  var oscSpeedLabelRight: NSTextField!

  var oscVolumeView: NSView!
  var oscToolbarView: NSStackView!
  var oscSliderView: NSView!

  var osdView: OSDView!
  var additionalInfoView: AdditionalInfoView!
  var bufferIndicatorView: BufferIndicatorView!
  var timePreviewView: TimePreviewView!
  var titlebarOnTopButton: NSButton!
  var thumbnailPeekView: ThumbnailPeekView!

  // MARK: - Status

  override var isOntop: Bool {
    didSet {
      titleBarView.updateOnTopIcon()
    }
  }

  /** For mpv's `geometry` option. We cache the parsed structure
   so never need to parse it every time. */
  var cachedGeometry: GeometryDef?

  var mousePosRelatedToWindow: CGPoint?
  var isDragging: Bool = false

  /// Frames remembered when the window was zoomed by double clicking the title bar.
  private var titlebarZoomState: (restore: NSRect, zoomed: NSRect)?

  lazy var liveText = LiveTextController(mainWindow: self)
  lazy var interactiveMode = InteractiveModeController(mainWindow: self)
  var pipStatus = PIPStatus.notInPIP
  var isVideoLoaded: Bool = false

  var shouldApplyInitialWindowSize = true
  /// The file the window was last sized for, together with the video size used at that time.
  /// Used to ignore the extra video size reports mpv can emit for the same file while it is opened.
  private var lastSizedFileURL: URL?
  private var lastSizedVideoSize: NSSize?
  var isWindowHidden: Bool = false
  var isWindowMiniaturizedDueToPip = false

  var isMouseInWindow: Bool = false
  /** flag to ignore abrupt momentum scrolls */
  private var isMomentumScrollingAllowed = false

  var isFastforwarding: Bool = false

  var isPausedDueToInactive: Bool = false
  var isPausedDueToMiniaturization: Bool = false
  var isPausedPriorToInteractiveMode: Bool = false

  var lastMagnification: CGFloat = 0.0
  var frameWhenStartedPinching = NSRect()

  /** Views that will show/hide when cursor moving in/out the window. */
  let fadeableViews = FadeableViewController()

  private var fadeableWindowButtons: [NSButton] = []

  // Left and right arrow buttons

  /** The maximum pressure recorded when clicking on the arrow buttons. */
  var maxPressure: Int32 = 0

  /** The value of speedValueIndex before Force Touch. */
  var oldIndex: Int = AppData.availableSpeedValues.count / 2

  /** When the arrow buttons were last clicked. */
  var lastClick = Date()

  /** The index of current speed in speed value array. */
  var speedValueIndex: Int = AppData.availableSpeedValues.count / 2 {
    didSet {
      if speedValueIndex < 0 || speedValueIndex >= AppData.availableSpeedValues.count {
        speedValueIndex = AppData.availableSpeedValues.count / 2
      }
    }
  }

  /** For force touch action */
  var isCurrentPressInSecondStage = false

  /** Whether current osd needs user interaction to be dismissed */
  var isShowingPersistentOSD = false
  var osdContext: Any?

  /** Activated during interactive mode to prevent video view from being compressed */
  var aspectRatioConstraintForInteractiveMode: NSLayoutConstraint?

  // MARK: - Enums

  // Window state

  enum FullScreenState: Equatable {
    case windowed
    case animating(toFullscreen: Bool, legacy: Bool, priorWindowedFrame: NSRect)
    case fullscreen(legacy: Bool, priorWindowedFrame: NSRect)

    var isFullscreen: Bool {
      switch self {
      case .fullscreen: return true
      case let .animating(toFullscreen: toFullScreen, legacy: _, priorWindowedFrame: _): return toFullScreen
      default: return false
      }
    }

    var isAnimatingToNativeFullScreen: Bool {
      if case .animating(_, false, _) = self { return true }
      return false
    }

    var priorWindowedFrame: NSRect? {
      get {
        switch self {
        case .windowed: return nil
        case .animating(_, _, let p): return p
        case .fullscreen(_, let p): return p
        }
      }
      set {
        guard let newRect = newValue else { return }
        switch self {
        case .windowed: return
        case let .animating(toFullscreen, legacy, _):
          self = .animating(toFullscreen: toFullscreen, legacy: legacy, priorWindowedFrame: newRect)
        case let .fullscreen(legacy, _):
          self = .fullscreen(legacy: legacy, priorWindowedFrame: newRect)
        }
      }
    }

    mutating func startAnimatingToFullScreen(legacy: Bool, priorWindowedFrame: NSRect) {
      self = .animating(toFullscreen: true, legacy: legacy, priorWindowedFrame: priorWindowedFrame)
    }

    mutating func startAnimatingToWindow() {
      guard case .fullscreen(let legacy, let priorWindowedFrame) = self else { return }
      self = .animating(toFullscreen: false, legacy: legacy, priorWindowedFrame: priorWindowedFrame)
    }

    mutating func finishAnimating() {
      switch self {
      case .windowed, .fullscreen: assertionFailure("something went wrong with the state of the world. One must be .animating to finishAnimating. Not \(self)")
      case .animating(let toFullScreen, let legacy, let frame):
        if toFullScreen {
          self = .fullscreen(legacy: legacy, priorWindowedFrame: frame)
        } else {
          self = .windowed
        }
      }
    }
  }

  var fsState: FullScreenState = .windowed {
    didSet {
      // Must not access mpv while it is asynchronously processing stop and quit commands.
      guard player.info.state.active else { return }
      switch fsState {
      case .fullscreen: player.mpv.setFlag(MPVOption.Window.fullscreen, true)
      case .animating:  return
      case .windowed:   player.mpv.setFlag(MPVOption.Window.fullscreen, false)
      }
      if oldValue.isAnimatingToNativeFullScreen {
        player.resumeDeferredSyncUITime()
      }
    }
  }

  // Animation state

  /// Animation state of he hide/show part
  enum UIAnimationState {
    case shown, hidden, willShow, willHide
  }

  var animationState: UIAnimationState = .shown
  var osdAnimationState: UIAnimationState = .hidden

  private var osdLastMessage: OSDMessage? = nil

  enum PIPStatus {
    case notInPIP
    case inPIP
    case intermediate
  }

  // MARK: - Observed user defaults

  // Cached user default values
  private lazy var oscPosition: Preference.OSCPosition = Preference.enum(for: .oscPosition)
  private lazy var arrowBtnFunction: Preference.ArrowButtonAction = Preference.enum(for: .arrowButtonAction)
  private lazy var pinchAction: Preference.PinchAction = Preference.enum(for: .pinchAction)
  lazy var displayTimeAndBatteryInFullScreen: Bool = Preference.bool(for: .displayTimeAndBatteryInFullScreen)

  private let localObservedPrefKeys: [Preference.Key] = [
    .oscPosition,
    .showChapterPos,
    .arrowButtonAction,
    .pinchAction,
    .blackOutMonitor,
    .useLegacyFullScreen,
    .displayTimeAndBatteryInFullScreen,
    .controlBarToolbarButtons,
    .alwaysShowOnTopIcon,
    .unlockWindowAspectRatio,
    .edgeToEdgeVideo,
    .compactUI,
    .dockedControlBarAndTitlebar,
    .useLiquidGlassOSC,
    .useLiquidGlassOSD,
    .useLiquidGlassSidebar,
    .enableLiveText
  ]

  override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
    guard let keyPath, let change else { return }
    super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)

    switch keyPath {
    case PK.oscPosition.rawValue:
      if let newValue = change[.newKey] as? Int {
        setupOnScreenController(withPosition: Preference.OSCPosition(rawValue: newValue) ?? .floating)
        liveText.updateOverlayInsets()
      }
    case PK.showChapterPos.rawValue:
      if let newValue = change[.newKey] as? Bool {
        (playSlider.cell as! PlaySliderCell).drawChapters = newValue
      }
    case PK.verticalScrollAction.rawValue:
      if let newValue = change[.newKey] as? Int {
        verticalScrollAction = Preference.ScrollAction(rawValue: newValue)!
      }
    case PK.horizontalScrollAction.rawValue:
      if let newValue = change[.newKey] as? Int {
        horizontalScrollAction = Preference.ScrollAction(rawValue: newValue)!
      }
    case PK.arrowButtonAction.rawValue:
      if let newValue = change[.newKey] as? Int {
        arrowBtnFunction = Preference.ArrowButtonAction(rawValue: newValue)!
        updateArrowButtons()
      }
    case PK.pinchAction.rawValue:
      if let newValue = change[.newKey] as? Int {
        pinchAction = Preference.PinchAction(rawValue: newValue)!
      }
    case PK.blackOutMonitor.rawValue:
      if let newValue = change[.newKey] as? Bool {
        if fsState.isFullscreen {
          newValue ? blackOutOtherMonitors() : removeBlackWindow()
        }
      }
    case PK.useLegacyFullScreen.rawValue:
      resetCollectionBehavior()
    case PK.displayTimeAndBatteryInFullScreen.rawValue:
      if let newValue = change[.newKey] as? Bool {
        displayTimeAndBatteryInFullScreen = newValue
        if !newValue {
          additionalInfoView.isHidden = true
        }
        fadeableViews.update()
      }
    case PK.controlBarToolbarButtons.rawValue:
      if let newValue = change[.newKey] as? [Int] {
        setupOSCToolbarButtons(newValue.compactMap(Preference.ToolBarButton.init(rawValue:)))
      }
    case PK.alwaysShowOnTopIcon.rawValue:
      titleBarView.updateOnTopIcon()
    case PK.dockedControlBarAndTitlebar.rawValue:
      setupVideoContainerConstraints()
      fadeableViews.update()
    case PK.edgeToEdgeVideo.rawValue:
      setupVideoContainerConstraints()
      fallthrough
    case PK.unlockWindowAspectRatio.rawValue:
      fadeableViews.update()
      titleBarView.updateRemoveBlackBarButton()
      handleVideoSizeChange(keepWindowSize: true)
    case PK.compactUI.rawValue:
      setWindowToolbar()
    case PK.useLiquidGlassOSD.rawValue:
      [additionalInfoView, bufferIndicatorView].forEach {
        $0?.setStyle(Preference.liquidGlass(.osd) ? .liquidGlass : .visualEffect)
      }
      osdView.setStyle(.transparent, force: true)
    case PK.enableLiveText.rawValue:
      if #available(macOS 13, *), let newValue = change[.newKey] as? Bool {
        let buttons = oscToolbarView.subviews as! [NSButton]
        if let btn = buttons.first(where: { $0.tag == Preference.ToolBarButton.liveText.rawValue }) {
          btn.image = newValue ? Preference.ToolBarButton.liveText.alternateImage() : Preference.ToolBarButton.liveText.image()
        }
        if newValue {
          liveText.requestAnalysis()
        } else {
          liveText.clearAnalysis()
        }
      }
    default:
      return
    }
  }

  // MARK: - Outlets

  var standardWindowButtons: [NSButton] {
    get {
      return ([.closeButton, .miniaturizeButton, .zoomButton, .documentIconButton] as [NSWindow.ButtonType]).compactMap {
        window?.standardWindowButton($0)
      }
    }
  }

  private func registerWindowButtonsAsFadeable() {
    fadeableWindowButtons.forEach { fadeableViews.remove($0) }
    fadeableWindowButtons = standardWindowButtons
    fadeableWindowButtons.forEach {
      fadeableViews.add($0) { [unowned self] in
        if sidebars.leadingSidebar.status != .hidden {
          return .alwaysShown
        }
        return fsState == .windowed && !Preference.isDocked ? .auto : .alwaysShown
      }
    }
  }

  /** Get the `NSTextField` of widow's title. */
  var titleTextField: NSTextField? {
    get {
      return window?.standardWindowButton(.closeButton)?.superview?.subviews.compactMap({ $0 as? NSTextField }).first
    }
  }

  @IBOutlet weak var pipOverlayView: NSVisualEffectView!

  lazy var pluginOverlayViewContainer: NSView! = {
    guard let window, let cv = window.contentView else { return nil }
    let view = NSView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    cv.addSubview(view, positioned: .below, relativeTo: pipOverlayView)
    Utility.quickConstraints(["H:|[v]|", "V:|[v]|"], ["v": view])
    return view
  }()

  private var videoViewConstraints: [NSLayoutConstraint.Attribute: NSLayoutConstraint] = [:]
  private var videoContainerConstraints: [NSLayoutConstraint.Attribute: NSLayoutConstraint] = [:]
  /// Width reserved on the video container's horizontal edges by docked sidebars.
  private var sidebarVideoInsets: [SidebarController.Side: CGFloat] = [:]

  override var mouseActionDisabledViews: [NSView?] {
    sidebars.mouseActionDisabledViews + [currentControlBar, titleBarView]
  }

  // MARK: - PIP

  lazy var _pip: PIPViewController = {
    let pip = VideoPIPViewController()
    pip.delegate = self
    return pip
  }()

  var pip: PIPViewController {
    _pip
  }

  var pipVideo: NSViewController!

  // MARK: - Initialization

  override func windowDidLoad() {
    super.windowDidLoad()
    MemoryUsage.shared.logUsage("after window loaded")

    guard let window, let cv = window.contentView else { return }

    window.styleMask.insert(.fullSizeContentView)

    // need to deal with control bar, so we handle it manually
    // w.isMovableByWindowBackground  = true

    // set background color to black
    window.backgroundColor = window.effectiveAppearance.isDark ? .black : .white

    // size
    window.minSize = AppData.mainWindowMinSize
    window.aspectRatio = AppData.sizeWhenNoVideo
    setWindowToolbar()
    cv.autoresizesSubviews = false
    cv.addGestureRecognizer(magnificationGestureRecognizer)

    // Work around a bug in macOS Ventura where HDR content becomes dimmed when playing in full
    // screen mode once overlaying views are fully hidden (issue #3844). After applying this
    // workaround another bug in Ventura where an external monitor goes black could not be
    // reproduced (issue #4015). The workaround adds a tiny subview with such a low alpha level it
    // is invisible to the human eye. This workaround may not be effective in all cases.
    if #available(macOS 13, *), Preference.bool(for: .enableHdrWorkaround) {
      let view = NSView(frame: NSRect(origin: .zero, size: NSSize(width: 0.1, height: 0.1)))
      view.wantsLayer = true
      view.layer?.backgroundColor = NSColor.black.cgColor
      view.layer?.opacity = 0.01
      cv.addSubview(view)
    }

    videoViewContainer = NSView()
    videoViewContainer.translatesAutoresizingMaskIntoConstraints = false

    DispatchQueue.main.async { [weak self] in
      if #available(macOS 14, *) {
        self?.sidebars.quickSettingView.loadViewIfNeeded()
        self?.sidebars.playlistView.loadViewIfNeeded()
        self?.sidebars.pluginView.loadViewIfNeeded()
      } else {
        _ = self?.sidebars.quickSettingView.view
        _ = self?.sidebars.playlistView.view
        _ = self?.sidebars.pluginView.view
      }
    }

    // create translucent views
    oscBottomView = OSCBottomView(mainWindow: self)
    cv.addSubview(oscBottomView)
    oscFloatingView = OSCFloatingView(mainWindow: self)
    cv.addSubview(oscFloatingView)
    osdView = OSDView(mainWindow: self)
    cv.addSubview(osdView)
    additionalInfoView = AdditionalInfoView(mainWindow: self)
    cv.addSubview(additionalInfoView)
    bufferIndicatorView = BufferIndicatorView(mainWindow: self)
    cv.addSubview(bufferIndicatorView)
    titleBarView = Titlebar(mainWindow: self)
    cv.addSubview(titleBarView)
    sidebars.installSubviews(in: cv)

    // thumbnail peek view
    thumbnailPeekView = ThumbnailPeekView()
    cv.addSubview(thumbnailPeekView)
    self.timePreviewView = TimePreviewView(mainWindow: self)
    cv.addSubview(timePreviewView)
    thumbnailPeekView.isHidden = true
    timePreviewView.isHidden = true
    timePreviewView.textField.font = .monospacedDigitFont(for: .small)

    // osc

    oscBottomView.padding(.horizontal)

    self.oscVolumeView = NSView()
    oscVolumeView.translatesAutoresizingMaskIntoConstraints = false
    // Volume area is hidden.
    oscVolumeView.isHidden = true

    volumeSlider.size(width: 70)

    oscVolumeView.addSubview(muteButton)
    oscVolumeView.addSubview(volumeSlider)
    muteButton.size(width: 24, height: 24)
      .padding(.vertical, .leading(4)).spacing(.trailing(4), to: volumeSlider)
    volumeSlider.size(width: 70).center(.y)
      .padding(.trailing(6))

    self.oscPlayControlView = NSStackView()
    oscPlayControlView.translatesAutoresizingMaskIntoConstraints = false
    oscPlayControlView.orientation = .horizontal
    oscPlayControlView.alignment = .centerY
    oscPlayControlView.spacing = 0

    self.leftArrowButton = NSButton(image: .speedl, target: self, action: #selector(leftButtonAction))
    leftArrowButton.maxAcceleratorLevel = 5

    self.rightArrowButton = NSButton(image: .speed, target: self, action: #selector(rightButtonAction))
    rightArrowButton.maxAcceleratorLevel = 5

    [playButton, leftArrowButton, rightArrowButton].forEach { button in
      button!.translatesAutoresizingMaskIntoConstraints = false
      button!.bezelStyle = .smallSquare
      button!.isBordered = false
      button!.size(width: 24, height: 24)
      // Glyphs sit on a fully transparent background; render them at 40% opacity.
      button!.alphaValue = 0.4
    }

    // Only the play/pause button is kept in the control bar.
    leftArrowButton.isHidden = true
    rightArrowButton.isHidden = true

    self.oscSpeedLabelLeftContainer = NSView()
    self.oscSpeedLabelRightContainer = NSView()
    [oscSpeedLabelLeftContainer, oscSpeedLabelRightContainer].forEach { view in
      view!.translatesAutoresizingMaskIntoConstraints = false
      view!.size(width: 30)  // label: 26 + padding: 8
    }

    self.oscSpeedLabelLeft = NSTextField(labelWithString: "")
    self.oscSpeedLabelRight = NSTextField(labelWithString: "")
    [oscSpeedLabelLeft, oscSpeedLabelRight].forEach { label in
      label!.translatesAutoresizingMaskIntoConstraints = false
      label!.font = .systemFont(ofSize: 10)
      label!.textColor = .secondaryLabelColor
    }
    oscSpeedLabelLeftContainer.addSubview(oscSpeedLabelLeft)
    oscSpeedLabelLeft.padding(.vertical, .trailing(8))
    oscSpeedLabelRightContainer.addSubview(oscSpeedLabelRight)
    oscSpeedLabelRight.padding(.vertical, .leading(8))

    self.oscPlayControlMiddleView = NSStackView(views: [leftArrowButton, playButton, rightArrowButton])
    oscPlayControlMiddleView.translatesAutoresizingMaskIntoConstraints = false
    oscPlayControlMiddleView.orientation = .horizontal
    oscPlayControlMiddleView.alignment = .centerY
    oscPlayControlMiddleView.spacing = 24

    self.oscToolbarView = NSStackView()
    oscToolbarView.translatesAutoresizingMaskIntoConstraints = false
    oscToolbarView.orientation = .horizontal
    oscToolbarView.alignment = .centerY
    oscToolbarView.spacing = 0
    oscToolbarView.size(height: 24)

    self.oscSliderView = TimeLabelOverflowedView()
    [leftLabel, rightLabel].forEach { label in
      label!.textColor = .secondaryLabelColor
      label!.alignment = .center
      label!.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
      let minWidth = label!.widthAnchor.constraint(greaterThanOrEqualToConstant: 46)
      minWidth.priority = .defaultHigh
      minWidth.isActive = true
      label!.alphaValue = 0.4
    }
    oscSliderView.translatesAutoresizingMaskIntoConstraints = false
    oscSliderView.addSubview(leftLabel)
    oscSliderView.addSubview(rightLabel)
    oscSliderView.addSubview(playSlider)

    // Keep the timeline centered in the control bar and half of its width.
    let sliderWidth = playSlider.widthAnchor.constraint(equalTo: oscSliderView.widthAnchor, multiplier: 0.5)
    sliderWidth.priority = .defaultHigh
    sliderWidth.isActive = true
    playSlider.centerXAnchor.constraint(equalTo: oscSliderView.centerXAnchor).isActive = true

    // Time labels hug the ends of the slider but never dictate its position.
    leftLabel.trailingAnchor.constraint(equalTo: playSlider.leadingAnchor, constant: -2).isActive = true
    leftLabel.leadingAnchor.constraint(greaterThanOrEqualTo: oscSliderView.leadingAnchor, constant: 2).isActive = true
    leftLabel.centerYAnchor.constraint(equalTo: playSlider.centerYAnchor).isActive = true
    rightLabel.leadingAnchor.constraint(equalTo: playSlider.trailingAnchor, constant: 2).isActive = true
    rightLabel.trailingAnchor.constraint(lessThanOrEqualTo: oscSliderView.trailingAnchor, constant: -2).isActive = true
    rightLabel.centerYAnchor.constraint(equalTo: playSlider.centerYAnchor).isActive = true
    playSlider.padding(.vertical(6))

    // osd

    osdView.padding(.trailing(greaterThan: 8), .bottom(greaterThan: 8))
      .spacing(.top(-8), to: titleBarView)
      .spacing(.leading(0), to: sidebars.leadingSidebar.view)

    // additional info view

    additionalInfoView.padding(.leading(greaterThan: 8), .bottom(greaterThan: 8))
      .spacing(.top(8), to: titleBarView)
      .spacing(.trailing(8), to: sidebars.trailingSidebar.view)
    additionalInfoView.isHidden = true

    // buffer indicator view

    bufferIndicatorView.center()
    bufferIndicatorView.update()

    [additionalInfoView, bufferIndicatorView].forEach {
      $0?.setStyle(Preference.liquidGlass(.osd) ? .liquidGlass : .visualEffect)
    }
    osdView.setStyle(.transparent, force: true)

    // titlebar

    titleBarView.padding(.horizontal)

    // video view

    cv.addSubview(videoViewContainer, positioned: .below, relativeTo: nil)
    setupVideoContainerConstraints()

    addVideoViewToWindow()
    player.initVideo()
    videoView.postsFrameChangedNotifications = true

    // osc views

    oscFloatingView.setupConstraints()
    oscPlayControlView.addView(oscSpeedLabelLeftContainer, in: .center)
    oscPlayControlView.addView(oscPlayControlMiddleView, in: .center)
    oscPlayControlView.addView(oscSpeedLabelRightContainer, in: .center)
    // Video controllers and timeline indicators should not flip in a right-to-left language.
    oscPlayControlView.userInterfaceLayoutDirection = .leftToRight
    setupOnScreenController(withPosition: oscPosition, forced: true)
    let buttons = (Preference.array(for: .controlBarToolbarButtons) as? [Int] ?? []).compactMap(Preference.ToolBarButton.init(rawValue:))
    updateArrowButtons()
    setupOSCToolbarButtons(buttons)
    // The control bar background stays transparent; only the toolbar icons are 80% opaque.
    oscToolbarView.alphaValue = 0.8

    // fade-able views

    registerWindowButtonsAsFadeable()

    fadeableViews.add(titleBarView) { [unowned self] in
      if fsState == .windowed {
        Preference.isDocked ? .alwaysShown : .auto
      } else { // full screen
        oscPosition == .top ? .auto : .alwaysHidden
      }
    }

    fadeableViews.add(additionalInfoView) { [unowned self] in
      if fsState == .windowed {
        .alwaysHidden
      } else {
        Preference.bool(for: .displayTimeAndBatteryInFullScreen) ? .auto : .alwaysHidden
      }
    }

    fadeableViews.add(oscBottomView) { [unowned self] in
      if oscPosition == .bottom {
        Preference.isDocked ? .alwaysShown : .auto
      } else {
        .alwaysHidden
      }
    }

    fadeableViews.add(oscFloatingView) { [unowned self] in
      oscPosition == .floating ? .auto : .alwaysHidden
    }

    fadeableViews.update()

    // other initialization
    cachedScreens = NSScreen.screens
    [pipOverlayView].forEach {
      $0?.state = .active
    }
    // hide other views
    osdView.isHidden = true
    oscSpeedLabelLeft.isHidden = true
    oscSpeedLabelRight.isHidden = true
    pipOverlayView.isHidden = true

    if player.disableUI { hideUI() }

    if let wf = windowFrameFromGeometry() {
      window.setFrame(wf, display: false)
    }

    // add user default observers
    observedPrefKeys.append(contentsOf: localObservedPrefKeys)
    localObservedPrefKeys.forEach { key in
      UserDefaults.standard.addObserver(self, forKeyPath: key.rawValue, options: .new, context: nil)
    }

    // add notification observers

    addObserver(to: .default, forName: NSView.frameDidChangeNotification, object: videoView) { [unowned self] _ in
      if case .animating(_, _, _) = fsState {
        forceDraw("window resized during animated enter or exit full screen")
      } else if !videoView.videoLayer.inLiveResize {
        forceDraw("window resized")
      } else if Preference.unlockWindowAspectRatio && videoView.isIdle {
        forceDraw("window resized with aspect ratio unlocked and paused")
      }
    }

    addObserver(to: .default, forName: NSApplication.didChangeScreenParametersNotification) { [unowned self] _ in
      // This observer handles a situation that the user connected a new screen or removed a screen
      let screens = NSScreen.screens

      // Activating extended dynamic range will cause notifications to be posted at a high rate
      // because the screen's maximumExtendedDynamicRangeColorComponentValue property keeps changing
      // as the display's brightness ramps up. This can continue to change if the display is
      // configured to automatically adjust brightness if ambient lighting is changing. Instruments
      // identified processing these notifications as a performance problem when they occur at a
      // high rate. Compare the current list of screens to the cached list and only process this
      // notification if changes require processing this notification.
      let screensChanged: Bool = {
        guard screens.count == cachedScreens.count else { return true }
        return zip(screens, cachedScreens).contains {
          $0.frame != $1.frame || $0.displayId != $1.displayId
        }
      }()
      guard screensChanged else { return }
      // Update the cached screens
      cachedScreens = screens

      log("Screen parameters have changed")
      DisplayController.shared.addNewDisplays()
      NSScreen.logAll(subsystem: subsystem)
      NSScreen.log("Window is on screen", window.screen, details: false, subsystem: subsystem)

      if fsState.isFullscreen && Preference.bool(for: .blackOutMonitor) {
        removeBlackWindow()
        blackOutOtherMonitors()
      }
      videoView.updateDisplayLink()
      // In normal full screen mode AppKit will automatically adjust the window frame if the window
      // is moved to a new screen such as when the window is on an external display and that display
      // is disconnected. In legacy full screen mode IINA is responsible for adjusting the window's
      // frame.
      guard fsState.isFullscreen, Preference.bool(for: .useLegacyFullScreen) else { return }
      setWindowFrameForLegacyFullScreen()
    }

    // Observe the loop knobs on the progress bar and update mpv when the knobs move.
    addObserver(to: .default, forName: .iinaPlaySliderLoopKnobChanged, object: playSlider.abLoopA) { [weak self] _ in
      guard let self else { return }
      let seconds = self.percentToSeconds(self.playSlider.abLoopA.doubleValue)
      self.player.abLoopA = seconds
      self.player.sendOSD(.abLoopUpdate(.aSet, VideoTime(seconds).stringRepresentation))
    }
    addObserver(to: .default, forName: .iinaPlaySliderLoopKnobChanged, object: playSlider.abLoopB) { [weak self] _ in
      guard let self else { return }
      let seconds = self.percentToSeconds(self.playSlider.abLoopB.doubleValue)
      self.player.abLoopB = seconds
      self.player.sendOSD(.abLoopUpdate(.bSet, VideoTime(seconds).stringRepresentation))
    }

    // Observers for toolbar buttons
    let notifications: [Notification.Name] = [.iinaPIPStatusChanged, .iinaFullscreenChanged, .iinaSidebarStatusChanged]
    notifications.forEach {
      NotificationCenter.default
        .addObserver(forName: $0, object: nil, queue: .main) { [weak self] n in
          self?.updateOSCToolbarButtons(n)
        }
    }

    player.events.emit(.windowLoaded)

    // Must workaround an AppKit defect in some versions of macOS. This defect is known to exist in
    // Catalina and Big Sur. The problem was not reproducible in early versions of Monterey. It
    // reappeared in Ventura. The status of other versions of macOS is unknown, however the
    // workaround should be safe to apply in any version of macOS. The problem was reported in
    // issues #4229, #3159, #3097 and #3253. The titles of open windows shown in the "Window" menu
    // are automatically managed by the AppKit framework. To improve performance PlayerCore caches
    // and reuses player instances along with their windows. This technique is valid and recommended
    // by Apple. But in some versions of macOS, if a window is reused the framework will display the
    // title first used for the window in the "Window" menu even after IINA has updated the title of
    // the window. This problem can also be seen when right-clicking or control-clicking the IINA
    // icon in the dock. As a workaround reset the window's title to "Window" before it is reused.
    // This is the default title AppKit assigns to a window when it is first created. Surprising and
    // rather disturbing this works as a workaround, but it does.
    window.title = "Window"

    // As there have been issues in this area, log details about the screen selection process.
    NSScreen.logAll(subsystem: subsystem)
    NSScreen.log("Window is on screen", window.screen, details: false, subsystem: subsystem)

    // If a video is not actively playing then the initial drawing of the view needs to be forced.
    // The forceDraw method will check to see if drawing is actually needed.
    forceDraw("window loaded")
  }

  func setWindowToolbar() {
    guard let window else { return }

    let compactUI = Preference.bool(for: .compactUI)
    let hasLeadingSidebar = sidebars.leadingSidebar.status != .hidden

    if (compactUI && !hasLeadingSidebar) || fsState != .windowed {
      window.toolbar = nil
    } else if hasLeadingSidebar {
      window.toolbar = NSToolbar()
      window.toolbarStyle = .unified
      window.toolbar?.displayMode = .iconOnly
    } else {
      window.toolbar = NSToolbar()
      window.toolbarStyle = .unifiedCompact
      window.toolbar?.displayMode = .iconOnly
    }
  }

  /// Returns the position in seconds for the given percent of the total duration of the video the percentage represents.
  ///
  /// The number of seconds returned must be considered an estimate that could change. The duration of the video is obtained from
  /// the [mpv](https://mpv.io/manual/stable/) `duration` property. The documentation for this property cautions that
  /// mpv is not always able to determine the duration and when it does return a duration it may be an estimate. If the duration is
  /// unknown this method will fallback to using the current playback position, if that is known. Otherwise this method will return zero.
  /// - Parameter percent: Position in the video as a percentage of the duration.
  /// - Returns: The position in the video the given percentage represents.
  private func percentToSeconds(_ percent: Double) -> Double {
    if let duration = player.info.videoDuration?.second {
      return duration * percent / 100
    } else if let position = player.info.videoPosition?.second {
      return position * percent / 100
    } else {
      return 0
    }
  }

  func addVideoViewToWindow() {
    if videoView.superview != nil {
      videoView.removeFromSuperview()
    }
    videoViewContainer.addSubview(videoView)
    videoView.translatesAutoresizingMaskIntoConstraints = false

    for constraint in videoViewConstraints.values {
      constraint.isActive = false
    }
    videoViewConstraints = [
      .leading: videoView.leadingAnchor.constraint(equalTo: videoViewContainer.leadingAnchor),
      .trailing: videoViewContainer.trailingAnchor.constraint(equalTo: videoView.trailingAnchor),
      .top: videoView.topAnchor.constraint(equalTo: videoViewContainer.topAnchor),
      .bottom: videoViewContainer.bottomAnchor.constraint(equalTo: videoView.bottomAnchor)
    ]
    layoutSides.forEach { videoViewConstraints[$0]?.isActive = true }
  }

  func updateVideoViewConstraints(_ constraints: [NSLayoutConstraint.Attribute: CGFloat]) {
    for (attr, value) in constraints {
      videoViewConstraints[attr]?.constant = value
    }
  }

  private func setupVideoContainerConstraints() {
    guard let cv = window?.contentView else { return }

    layoutSides.forEach { videoContainerConstraints[$0].flatMap(cv.removeConstraint) }
    if Preference.bool(for: .edgeToEdgeVideo) {
      videoContainerConstraints[.top] = NSLayoutConstraint(item: videoViewContainer!, attribute: .top, relatedBy: .equal,
                                                           toItem: cv, attribute: .top, multiplier: 1, constant: 0)
      videoContainerConstraints[.bottom] = NSLayoutConstraint(item: videoViewContainer!, attribute: .bottom, relatedBy: .equal,
                                                              toItem: cv, attribute: .bottom, multiplier: 1, constant: 0)
      // Sidebars are docked, not overlaid: the video container keeps the sidebar's width clear on
      // its horizontal edges so the video is never covered while a sidebar is visible.
      videoContainerConstraints[.leading] = NSLayoutConstraint(item: videoViewContainer!, attribute: .leading, relatedBy: .equal,
                                                                toItem: cv, attribute: .leading, multiplier: 1,
                                                                constant: sidebarVideoInsets[.leading] ?? 0)
      videoContainerConstraints[.trailing] = NSLayoutConstraint(item: cv, attribute: .trailing, relatedBy: .equal,
                                                                 toItem: videoViewContainer!, attribute: .trailing, multiplier: 1,
                                                                 constant: sidebarVideoInsets[.trailing] ?? 0)
    } else {
      let docked = Preference.bool(for: .dockedControlBarAndTitlebar)
      videoContainerConstraints[.top] = videoViewContainer.topAnchor
        .constraint(equalTo: docked ? titleBarView.bottomAnchor : cv.topAnchor)
      videoContainerConstraints[.bottom] = videoViewContainer.bottomAnchor
        .constraint(equalTo: docked ? oscBottomView.topAnchor : cv.bottomAnchor)
      videoContainerConstraints[.leading] = videoViewContainer.leadingAnchor
        .constraint(equalTo: sidebars.leadingSidebar.view.trailingAnchor)
      videoContainerConstraints[.trailing] = videoViewContainer.trailingAnchor
        .constraint(equalTo: sidebars.trailingSidebar.view.leadingAnchor)
    }
    layoutSides.forEach { videoContainerConstraints[$0]?.isActive = true }
  }

  private func updateVideoContainerConstraints(_ constraints: [NSLayoutConstraint.Attribute: CGFloat]) {
    for (attr, value) in constraints {
      videoContainerConstraints[attr]?.constant = value
    }
  }

  /// Constraint reserving a docked sidebar's width on the video container's edge.
  /// Returns nil for the legacy layout, where the video already tracks the sidebar views.
  func sidebarVideoInsetConstraint(for side: SidebarController.Side) -> NSLayoutConstraint? {
    guard Preference.bool(for: .edgeToEdgeVideo) else { return nil }
    return videoContainerConstraints[side == .leading ? .leading : .trailing]
  }

  /// Stores the inset so it survives a rebuild of the video container constraints.
  func recordSidebarVideoInset(_ width: CGFloat, for side: SidebarController.Side) {
    sidebarVideoInsets[side] = width
  }

  /// Total width reserved on the video by docked sidebars.
  private var dockedSidebarInset: CGFloat {
    sidebarVideoInsets.values.reduce(0, +)
  }

  /// Minimum width of the video area while a sidebar is docked.
  ///
  /// Below this the video would be reduced to a strip, so the window stops shrinking instead.
  /// The floating control bar is at least 200 points wide and sits one point inside the video
  /// area on either side, so the layout refuses to squeeze the video area below 202 points. The
  /// window minimum has to use the same value: with a smaller one the drag is allowed to go below
  /// what the layout supports, and the window is widened again as soon as the drag ends.
  private let minVideoWidthWithSidebar: CGFloat = 202

  /// Minimum window size while a sidebar is docked.
  ///
  /// The docked sidebar keeps its width when the window is resized, so the minimum width of the
  /// window has to grow by that width. Without this the window could be shrunk until it is narrower
  /// than the sidebar, which would cover the whole video area and leave the sidebar partly outside
  /// the window.
  private var dockedWindowMinSize: NSSize {
    NSSize(width: max(AppData.mainWindowMinSize.width, dockedSidebarInset + minVideoWidthWithSidebar),
           height: AppData.mainWindowMinSize.height)
  }

  /// Minimum window size for the current state.
  ///
  /// A Control + border drag crops the video by shrinking the window, and a tight crop often needs
  /// a window smaller than the normal minimum. The minimum is halved while cropping so the drag can
  /// go that far: `setFrame` is not limited by `minSize`, so this only widens the limit the crop
  /// drag applies itself. A docked sidebar keeps its width when the window shrinks, so the window
  /// cannot go below it and the normal minimum stays in place there.
  private var windowMinSize: NSSize {
    let base = dockedSidebarInset > 0 ? dockedWindowMinSize : AppData.mainWindowMinSize
    guard isCroppingVideo, dockedSidebarInset == 0 else { return base }
    // `minSize` is a frame size, and AppKit adds the height of the titlebar it reserves to it, so
    // that part is taken off here: the window then stops at half of the normal minimum on screen.
    return NSSize(width: base.width / 2, height: base.height / 2 - 10)
  }

  /// Keeps the window's minimum size in sync with the width reserved by docked sidebars.
  func updateWindowMinSizeForSidebars() {
    guard let window else { return }
    window.minSize = windowMinSize
    let cropping = isCroppingVideo && dockedSidebarInset == 0
    // While cropping the window may become narrower and shorter than the views it contains, so the
    // required constraints that keep those views inside the window are relaxed; otherwise Auto
    // Layout widens the window back to the size the views need as soon as the drag ends.
    oscFloatingView?.setMinimumWidthRelaxed(cropping)
    setOverlayConstraintsRelaxed(cropping)
  }

  /// Required constraints that keep the OSD and the info overlay inside the window.
  ///
  /// They are pinned to the titlebar and to the bottom of the window, so together with the fixed
  /// heights of those views they force a content height that a tight crop has to go below.
  private var relaxedOverlayConstraints: [NSLayoutConstraint] = []

  /// Relaxes the vertical overlay constraints so the window can become smaller than its overlays
  /// while cropping, and makes them required again once the crop has ended.
  private func setOverlayConstraintsRelaxed(_ relaxed: Bool) {
    guard let cv = window?.contentView else { return }
    if relaxed {
      guard relaxedOverlayConstraints.isEmpty else { return }
      let overlayViews: [NSView?] = [additionalInfoView, osdView, bufferIndicatorView]
      for c in cv.constraints where c.priority == .required {
        let vertical = [c.firstAttribute, c.secondAttribute].contains { $0 == .top || $0 == .bottom }
        guard vertical else { continue }
        let involved = [c.firstItem as? NSView, c.secondItem as? NSView].contains { item in
          guard let item else { return false }
          return overlayViews.contains { $0 === item }
        }
        guard involved else { continue }
        relaxedOverlayConstraints.append(c)
      }
      relaxedOverlayConstraints.forEach { $0.priority = .defaultLow }
    } else {
      relaxedOverlayConstraints.forEach { $0.priority = .required }
      relaxedOverlayConstraints.removeAll()
    }
  }

  /// Adds the width reserved by docked sidebars to a frame computed from the video size.
  ///
  /// The sidebars sit beside the video area, so a frame sized for the video alone would leave the
  /// video only the window width minus the sidebar and squeeze it. The extra width is added on the
  /// side the sidebar is docked on, while the video area keeps the size and position the frame gives
  /// it. The resulting window is wider than the video, so it is shrunk along the video's aspect
  /// ratio until it fits into the visible frame; otherwise the sidebar would be pushed off screen.
  private func frameIncludingDockedSidebars(_ rect: NSRect) -> NSRect {
    let inset = dockedSidebarInset
    guard inset > 0, rect.width > 0, rect.height > 0 else { return rect }
    let leading = sidebarVideoInsets[.leading] ?? 0
    let trailing = sidebarVideoInsets[.trailing] ?? 0
    let leadingOnLeft = videoView.userInterfaceLayoutDirection != .rightToLeft
    let leftInset = leadingOnLeft ? leading : trailing

    var frame = rect
    frame.origin.x -= leftInset
    frame.size.width += inset

    guard let visibleFrame = (window?.screen ?? NSScreen.main)?.visibleFrame else { return frame }
    let videoAspect = rect.width / rect.height
    guard videoAspect > 0, videoAspect.isFinite else { return frame }
    let maxVideoWidth = min(visibleFrame.width - inset, visibleFrame.height * videoAspect)
    guard maxVideoWidth > 0 else { return frame }
    let videoWidth = min(rect.width, maxVideoWidth)
    frame.size = NSSize(width: videoWidth + inset, height: videoWidth / videoAspect)
    return frame
  }

  /// A docked sidebar widens the window without changing its height, so the window aspect ratio has
  /// to keep the video's ratio plus the width reserved for the sidebar; otherwise the video area
  /// would also grow vertically.
  ///
  /// Note that the ratio must stay non-zero while the video's ratio is kept: setting `aspectRatio`
  /// to zero while IINA keeps rebuilding the window frame makes AppKit trap inside
  /// `-[NSWindow _adjustNeedsDisplayRegionForNewFrame:]` as soon as the user drags a window corner.
  /// The unlocked setting is the exception, because there the ratio is meant to be zero.
  func lockWindowAspectRatioForSidebar(dockedFrame frame: NSRect) {
    guard let window, frame.width.isFinite, frame.height.isFinite,
          frame.width > 0, frame.height > 0 else { return }
    updateWindowMinSizeForSidebars()
    guard !Preference.unlockWindowAspectRatio else {
      // With the aspect ratio unlocked the window must keep resizing freely in both directions.
      // A ratio set here would be enforced by AppKit on the next border drag: it would correct the
      // frame back to that ratio and move the window origin, which pushed the docked sidebar out
      // of the screen.
      window.aspectRatio = .zero
      window.resizeIncrements = NSSize(width: 1, height: 1)
      return
    }
    let videoSize = player.videoSizeForDisplay
    guard videoSize.0 > 0, videoSize.1 > 0 else {
      window.aspectRatio = frame.size
      return
    }
    let videoAspect = NSSize(width: CGFloat(videoSize.0), height: CGFloat(videoSize.1))
    window.aspectRatio = windowAspectRatio(includingSidebarsFor: videoAspect, height: frame.height)
  }

  /// Restores the video's aspect ratio once every sidebar has been hidden.
  func restoreWindowAspectRatioAfterSidebar() {
    updateWindowMinSizeForSidebars()
    let videoSize = player.videoSizeForDisplay
    guard videoSize.0 > 0, videoSize.1 > 0 else { return }
    setWindowAspectRatio(NSSize(width: videoSize.0, height: videoSize.1))
  }

  @objc func removeVideoViewBlackBars() {
    guard let window, Preference.unlockWindowAspectRatio, !fsState.isFullscreen else { return }

    let currentSize = videoViewContainer.frame.size
    let videoSize = player.videoSizeForDisplay
    let newSize = currentSize.crop(withAspect: CGFloat(videoSize.0) / CGFloat(videoSize.1))
    let dw = newSize.width - currentSize.width
    let dh = newSize.height - currentSize.height
    let currWindowSize = window.frame.size
    let newWindowSize = NSSize(width: currWindowSize.width + dw, height: currWindowSize.height + dh)
    let newFrame = window.frame.centeredResize(to: newWindowSize)

    window.setFrame(newFrame, display: true, animate: true)
  }

  private func setupOSCToolbarButtons(_ buttons: [Preference.ToolBarButton]) {
    let effectiveButtons = buttons.filter { $0 != .liveText || Preference.isLiveTextEnabled }
    oscToolbarView.views.forEach { oscToolbarView.removeView($0) }
    let liveTextEnabled = Preference.bool(for: .enableLiveText)
    for buttonType in effectiveButtons {
      let button = NSButton()
      OSCToolbarButton.setStyle(of: button, buttonType: buttonType, reducedWidth: false)
      if buttonType == .liveText && liveTextEnabled {
        button.image = Preference.ToolBarButton.liveText.alternateImage()
      }
      button.action = #selector(self.toolBarButtonAction(_:))
      oscToolbarView.addView(button, in: .trailing)
    }

//    let menuButton = NSButton()
//    menuButton.bezelStyle = .regularSquare
//    menuButton.image = .sf("chevron.forward.2")
//    menuButton.isBordered = false
//    menuButton.refusesFirstResponder = true
//    menuButton.size(width: Preference.ToolBarButton.frameSize, height: Preference.ToolBarButton.frameSize)
//    oscToolbarView.addView(menuButton, in: .trailing)
  }

  @objc
  private func updateOSCToolbarButtons(_ notification: Notification) {
    func highlight(_ button: Preference.ToolBarButton, _ isHighlighted: Bool) {
      let buttons = oscToolbarView.subviews as! [NSButton]
      let currentButton = buttons.first(where: { $0.tag == button.rawValue })
      currentButton?.image = isHighlighted ? button.alternateImage() : button.image()
    }

    let enable = (notification.userInfo?["enable"] as? Bool ?? false)
    switch notification.name {
    case .iinaPIPStatusChanged:
      highlight(.pip, enable)
    case .iinaFullscreenChanged:
      highlight(.fullScreen, enable)
    case .iinaSidebarStatusChanged:
      // no userInfo is provided in this notification
      highlight(.settings, sidebars.isShowing(.settings))
      highlight(.plugins, sidebars.isShowing(.plugins))
      highlight(.playlist, sidebars.isShowing(.playlist))
      fadeableViews.update()
      // Docking a sidebar changes the window geometry, so a remembered title bar zoom frame is
      // no longer a valid size to restore to.
      titlebarZoomState = nil
    default:
      break
    }
  }

  private func setupOnScreenController(withPosition newPosition: Preference.OSCPosition, forced: Bool = false) {
    guard forced || oscPosition != newPosition else { return }

    let isSwitchingToTop = newPosition == .top
    let isSwitchingFromTop = oscPosition == .top
    let isFloating = newPosition == .floating

    // reset
    [oscFloatingView, oscBottomView].forEach { $0.isHidden = true }

    oscFloatingView.isDragging = false

    // detach all fragment views
    [oscFloatingView.oscTopView, titleBarView.oscView, oscBottomView.oscView].forEach { stackView in
      stackView!.views.forEach {
        stackView!.removeView($0)
      }
    }
    [oscSliderView, oscPlayControlView, oscToolbarView, oscVolumeView].forEach {
        $0!.removeFromSuperview()
    }

    let isInFullScreen = fsState.isFullscreen
    titleBarView.update(hasOSC: isSwitchingToTop, inFullScreen: isInFullScreen)

    if isSwitchingFromTop && isInFullScreen {
      titleBarView.isHidden = true
    }

    oscBottomView.updateVerticalConstraint(isDisplaying: newPosition == .bottom)

    oscPosition = newPosition

    // add fragment views
    switch oscPosition {
    case .floating:
      currentControlBar = oscFloatingView
      oscPlayControlView.setVisibilityPriority(.detachOnlyIfNecessary, for: oscSpeedLabelLeftContainer)
      oscPlayControlView.setVisibilityPriority(.detachOnlyIfNecessary, for: oscSpeedLabelRightContainer)
      oscFloatingView.oscTopView.addView(oscVolumeView, in: .leading)
      oscFloatingView.oscTopView.addView(oscToolbarView, in: .trailing)
      oscFloatingView.oscTopView.addView(oscPlayControlView, in: .center)
      oscFloatingView.oscTopView.setVisibilityPriority(.notVisible, for: oscVolumeView)
      oscFloatingView.oscTopView.setVisibilityPriority(.detachOnlyIfNecessary, for: oscToolbarView)
      oscFloatingView.oscTopView.setClippingResistancePriority(.defaultLow, for: .horizontal)
      oscFloatingView.oscBottomView.addSubview(oscSliderView)
      Utility.quickConstraints(["H:|[v]|", "V:|[v]|"], ["v": oscSliderView])
      Utility.quickConstraints(["H:|-(>=0)-[v]-(>=0)-|"], ["v": oscPlayControlView])
      oscFloatingView.initPosition()
    case .top:
      let oscTopMainView = titleBarView.oscView!
      currentControlBar = nil
      oscPlayControlView.setVisibilityPriority(.notVisible, for: oscSpeedLabelLeftContainer)
      oscPlayControlView.setVisibilityPriority(.notVisible, for: oscSpeedLabelRightContainer)
      oscTopMainView.addView(oscVolumeView, in: .trailing)
      oscTopMainView.addView(oscToolbarView, in: .trailing)
      oscTopMainView.addView(oscPlayControlView, in: .leading)
      oscTopMainView.addView(oscSliderView, in: .leading)
      oscTopMainView.setClippingResistancePriority(.defaultLow, for: .horizontal)
      oscTopMainView.setVisibilityPriority(.mustHold, for: oscSliderView)
      oscTopMainView.setVisibilityPriority(.notVisible, for: oscVolumeView)
      oscTopMainView.setVisibilityPriority(.detachEarlier, for: oscToolbarView)
    case .bottom:
      oscBottomView.isHidden = false
      let oscBottomMainView = oscBottomView.oscView!
      currentControlBar = oscBottomView
      oscPlayControlView.setVisibilityPriority(.notVisible, for: oscSpeedLabelLeftContainer)
      oscPlayControlView.setVisibilityPriority(.notVisible, for: oscSpeedLabelRightContainer)
      oscBottomMainView.addView(oscVolumeView, in: .trailing)
      oscBottomMainView.addView(oscToolbarView, in: .trailing)
      oscBottomMainView.addView(oscPlayControlView, in: .leading)
      oscBottomMainView.addView(oscSliderView, in: .leading)
      oscBottomMainView.setClippingResistancePriority(.defaultLow, for: .horizontal)
      oscBottomMainView.setVisibilityPriority(.mustHold, for: oscSliderView)
      oscBottomMainView.setVisibilityPriority(.notVisible, for: oscVolumeView)
      oscBottomMainView.setVisibilityPriority(.detachEarlier, for: oscToolbarView)
    }

    oscPlayControlMiddleView.spacing = isFloating ? 24: 16

    fadeableViews.update()
    showUI()
  }

  // MARK: - Mouse / Trackpad events

  override func keyDown(with event: NSEvent) {
    if isShowingPersistentOSD {
      let keyCode = KeyCodeHelper.mpvKeyCode(from: event)
      let normalizedKeyCode = KeyCodeHelper.normalizeMpv(keyCode)

      if normalizedKeyCode == "ESC", osdView.performKeyEquivalent(with: event) {
        log("ESC key was handled by OSD", level: .verbose)
        return
      }
    }

    super.keyDown(with: event)
  }

  @discardableResult
  override func handleKeyBinding(_ keyBinding: KeyMapping) -> Bool {
    let success = super.handleKeyBinding(keyBinding)
    if success && keyBinding.action.first! == MPVCommand.screenshot.rawValue {
      player.sendOSD(.screenshot)
    }

    if !keyBinding.isIINACommand {
      switch keyBinding.action.first! {
      case MPVCommand.showProgress.rawValue:
        player.sendOSD(.showTime(player.info.progress))
      default: ()
      }
    }

    return success
  }

  override func pressureChange(with event: NSEvent) {
    if isCurrentPressInSecondStage == false && event.stage == 2 {
      performMouseAction(Preference.enum(for: .forceTouchAction))
      isCurrentPressInSecondStage = true
    } else if event.stage == 1 {
      isCurrentPressInSecondStage = false
    }
  }

  /// Workaround for issue #4183, Cursor remains visible after resuming playback with the touchpad using secondary click
  ///
  /// When IINA hides the OSC it also calls the macOS AppKit method `NSCursor.setHiddenUntilMouseMoves` to hide the
  /// cursor. In macOS Catalina that method works as documented and keeps the cursor hidden until the mouse moves. Starting with
  /// macOS Big Sur the cursor becomes visible if mouse buttons are clicked without moving the mouse. To workaround this defect
  /// call this method again to keep the cursor hidden when the OSC is not visible.
  ///
  /// This erroneous behavior has been reported to Apple as: "Regression in NSCursor.setHiddenUntilMouseMoves"
  /// Feedback number FB11963121
  private func workaroundCursorDefect() {
    guard animationState == .hidden else { return }
    NSCursor.setHiddenUntilMouseMoves(true)
  }

  override func mouseDown(with event: NSEvent) {
    if Logger.isEmitting(.verbose) {
      log("MainWindow mouseDown @ \(event.locationInWindow)", level: .verbose)
    }
    workaroundCursorDefect()
    // do nothing if it's related to floating OSC
    guard !oscFloatingView.isDragging else { return }
    mousePosRelatedToWindow = event.locationInWindow
    let consumedBySidebar = sidebars.handleMouseDown(event, at: event.locationInWindow)
    // currently, it only passes the event to plugins in super
    if !consumedBySidebar {
      super.mouseDown(with: event)
    }
  }

  override func mouseDragged(with event: NSEvent) {
    if sidebars.handleMouseDragged(event) {
      return
    }
    if !fsState.isFullscreen {
      guard !oscFloatingView.isDragging else { return }

      if let mousePosRelatedToWindow {
        if !isDragging {
          /// Require that the user must drag the cursor at least a small distance for it to start a "drag" (`isDragging==true`)
          /// The user's action will only be counted as a click if `isDragging==false` when `mouseUp` is called.
          /// (Apple's trackpad in particular is very sensitive and tends to call `mouseDragged()` if there is even the slightest
          /// roll of the finger during a click, and the distance of the "drag" may be less than `minimumInitialDragDistance`)
          if mousePosRelatedToWindow.distance(to: event.locationInWindow) <= minimumInitialDragDistance {
            return
          }
          if Logger.isEmitting(.verbose) {
            log("MainWindow mouseDrag: minimum dragging distance was met", level: .verbose)
          }
          isDragging = true
        }
        window?.performDrag(with: event)
        super.informPluginMouseDragged(with: event)
      }
    }
  }

  override func mouseUp(with event: NSEvent) {
    if Logger.isEmitting(.verbose) {
      log("MainWindow mouseUp @ \(event.locationInWindow), isDragging: \(isDragging), resizingSidebar: \(String(describing: sidebars.resizingSidebarSide)), clickCount: \(event.clickCount)", level: .verbose)
    }
    workaroundCursorDefect()
    mousePosRelatedToWindow = nil
    if isDragging {
      // if it's a mouseup after dragging window
      isDragging = false
    } else if sidebars.handleMouseUp(event) {
      // sidebar handled it (resize finish or click-outside-to-dismiss)
    } else {
      super.mouseUp(with: event)
    }
  }

  /// Handles a double click on the title bar.
  ///
  /// - Returns: `true` if the event was handled and must not be delivered any further.
  func handleTitlebarDoubleClick(_ event: NSEvent) -> Bool {
    guard loaded, let window, !fsState.isFullscreen else { return false }
    guard let hitView = window.contentView?.hitTest(event.locationInWindow) else { return false }
    // The click must land on the title bar itself, not on one of the buttons it contains.
    var view: NSView? = hitView
    while let current = view, current !== titleBarView {
      if current is NSButton { return false }
      view = current.superview
    }
    guard view === titleBarView else { return false }
    // The standard window buttons (close, minimize, zoom) are not part of the content view but
    // they are drawn on top of it.
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      if let button = window.standardWindowButton(type),
         button.convert(button.bounds, to: nil).contains(event.locationInWindow) {
        return false
      }
    }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize":
      window.performMiniaturize(nil)
    case "None":
      break
    default:
      toggleWindowZoom()
    }
    return true
  }

  /// Toggles the window between the current size and a maximized size that keeps the video's
  /// aspect ratio. The frames are managed here instead of relying on `NSWindow.performZoom(_:)`
  /// because AppKit's standard frame is not compatible with the window's aspect ratio constraint,
  /// which made a second double click on the title bar unable to restore the previous frame.
  /// `NSWindow.zoom(_:)` is deliberately avoided as well: when the window is resized to the
  /// screen's full geometry macOS's window manager registers it as a tiled ("fill") window and
  /// takes over its geometry, which overrides the frame set to restore the window.
  private func toggleWindowZoom() {
    guard let window, !fsState.isFullscreen else { return }
    // Zooming the window is a way to reset the framing of the video, so any crop is removed.
    clearCroppingVideo()
    let currentFrame = window.frame
    let animate = !Preference.bool(for: .disableAnimations)

    if let state = titlebarZoomState, state.zoomed.isNearlyEqual(to: currentFrame) {
      titlebarZoomState = nil
      log("Restoring window frame from title bar zoom: \(state.restore)")
      setFrameAnimated(state.restore, animate: animate)
      updateWindowParametersForMPV(withFrame: state.restore)
      return
    }
    guard let zoomedFrame = zoomedWindowFrame(for: window),
          !zoomedFrame.isNearlyEqual(to: currentFrame) else { return }
    titlebarZoomState = (currentFrame, zoomedFrame)
    log("Zooming window frame to: \(zoomedFrame)")
    setFrameAnimated(zoomedFrame, animate: animate)
    updateWindowParametersForMPV(withFrame: zoomedFrame)
  }

  /// Sets the window frame, marking the animation so that it is not mistaken for a border drag.
  private func setFrameAnimated(_ frame: NSRect, animate: Bool) {
    guard let window else { return }
    isAnimatingWindowFrame = true
    window.setFrame(frame, display: true, animate: animate)
    isAnimatingWindowFrame = false
  }

  override func otherMouseDown(with event: NSEvent) {
    workaroundCursorDefect()
    super.otherMouseDown(with: event)
  }

  override func otherMouseUp(with event: NSEvent) {
    workaroundCursorDefect()
    super.otherMouseUp(with: event)
  }

  /// Workaround for issue #4183, Cursor remains visible after resuming playback with the touchpad using secondary click
  ///
  /// AppKit contains special handling for [rightMouseDown](https://developer.apple.com/documentation/appkit/nsview/event_handling/1806802-rightmousedown) having to do with contextual menus.
  /// Even though the documentation indicates the event will be passed up the responder chain, the event is not being received by the
  /// window controller. We are having to catch the event in the view. Because of that we do not call the super method and instead
  /// return to the view.`
  override func rightMouseDown(with event: NSEvent) {
    workaroundCursorDefect()
    super.rightMouseDown(with: event)
  }

  override func rightMouseUp(with event: NSEvent) {
    workaroundCursorDefect()
    super.rightMouseUp(with: event)
  }

  override internal func performMouseAction(_ action: Preference.MouseClickAction) {
    super.performMouseAction(action)
    switch action {
    case .fullscreen:
      toggleWindowFullScreen()
    case .hideOSC:
      hideUIAndCursor()
    case .togglePIP:
      menuTogglePIP(.dummy)
    case .abLoop:
      player.abLoop()
    case .resetSpeed:
      player.setSpeed(1.0)
    default:
      break
    }
  }

  override func scrollWheel(with event: NSEvent) {
    guard !interactiveMode.isActive else { return }
    if !isMomentumScrollingAllowed && !event.momentumPhase.isEmpty {
      // ignore delta caused by abrupt momentum phases
      return
    }
    /**
     reference: https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/HandlingTouchEvents/HandlingTouchEvents.html#//apple_ref/doc/uid/10000060i-CH13

     normal momentum scrolling will be like this:
        phase=Began momentumPhase=None
        phase=Changed momentumPhase=None
        ...
        **phase=Ended** momentumPhase=None
        **phase=None** momentumPhase=None
        phase=None **momentumPhase=Began**

     abnormal momentum scrolling, e.g. after dismissing notification banner quickly like:
        phase=None **momentumPhase=Began/Changed**
     */
    isMomentumScrollingAllowed = event.phase.contains(.ended) || isMouseInWindow // previous
    if event.inAnyOf([playSlider]) && playSlider.isEnabled {
      seekOverride = true
    } else if event.inAnyOf([volumeSlider]) && volumeSlider.isEnabled {
      volumeOverride = true
    } else {
      guard !event.inAnyOf([currentControlBar]) else { return }
    }

    guard !event.inAnyOf(sidebars.mouseActionDisabledViews + [titleBarView])
               || seekOverride || volumeOverride else { return }

    super.scrollWheel(with: event)

    seekOverride = false
    volumeOverride = false
  }

  override func mouseEntered(with event: NSEvent) {
    guard !interactiveMode.isActive else { return }
    guard let obj = event.trackingArea?.userInfo?["obj"] as? Int else {
      log("No data for tracking area", level: .warning)
      return
    }
    mouseExitEnterCount += 1
    if obj == 0 {
      // main window
      isMouseInWindow = true
      showUI()
      updateTimer()
    } else if obj == 1 {
      // slider
      if oscFloatingView.isDragging { return }
      refreshSeekTimeAndThumbnail(from: event)
    }
  }

  override func mouseExited(with event: NSEvent) {
    guard !interactiveMode.isActive else { return }
    guard let obj = event.trackingArea?.userInfo?["obj"] as? Int else {
      log("No data for tracking area", level: .warning)
      return
    }
    mouseExitEnterCount += 1
    if obj == 0 {
      // main window
      isMouseInWindow = false
      if oscFloatingView.isDragging { return }
      destroyTimer()
      hideUI()
      // reset after moved out of window
      isMomentumScrollingAllowed = false
    } else if obj == 1 {
      // slider
      refreshSeekTimeAndThumbnail(from: event)
    }
  }

  override func mouseMoved(with event: NSEvent) {
    guard !interactiveMode.isActive else { return }

    refreshSeekTimeAndThumbnail(from: event)
    if isMouseInWindow {
      showUI()
    }
    // check whether mouse is in osc
    if event.inAnyOf([currentControlBar, titleBarView]) {
      destroyTimer()
    } else {
      updateTimer()
    }
  }

  @objc func handleMagnifyGesture(recognizer: NSMagnificationGestureRecognizer) {
    guard pinchAction != .none else { return }
    guard !interactiveMode.isActive, let window, let screenFrame = NSScreen.main?.visibleFrame else { return }

    switch pinchAction {
    case .none:
      return
    case .fullscreen:
      // enter/exit fullscreen
      if recognizer.state == .began {
        let isEnlarge = recognizer.magnification > 0
        if isEnlarge != fsState.isFullscreen {
          recognizer.state = .recognized
          self.toggleWindowFullScreen()
        }
      }
    case .windowSize:
      if fsState.isFullscreen { return }

      // adjust window size
      if recognizer.state == .began {
        // began
        lastMagnification = recognizer.magnification
        videoView.videoLayer.inLiveResize = true
        frameWhenStartedPinching = window.frame
      } else if recognizer.state == .changed {
        // changed
        let offset = recognizer.magnification - lastMagnification + 1.0;
        let newWidth = window.frame.width * offset
        let newHeight = newWidth / frameWhenStartedPinching.size.aspect

        //Check against max & min threshold
        if newHeight < screenFrame.height && newHeight > AppData.mainWindowMinSize.height && newWidth > AppData.mainWindowMinSize.width {
          let newSize = NSSize(width: newWidth, height: newHeight);
          window.setFrame(frameWhenStartedPinching.centeredResize(to: newSize), display: true)
        }

        lastMagnification = recognizer.magnification
      } else if recognizer.state == .ended {
        updateWindowParametersForMPV()
        videoView.videoLayer.inLiveResize = false
      }
    }
  }

  // MARK: - Window delegate: Open / Close

  /// Displays the window.
  /// - Important: AppKit will refuse to move a window to a different screen before the window has been shown. If the origin
  ///     places the window on a screen other than `window.screen` then
  ///     [showWindow](https://developer.apple.com/documentation/appkit/nswindowcontroller/showwindow(_:))
  ///     will adjust the origin such that the window is within the current screen of the window. This will happen when
  ///     `determineScreenToUse` selects a different screen for the window based on `MainWindowLastPosition`.  To
  ///     workaround the AppKit behavior requires allowing `showWindow` to complete and then resetting the origin to display the
  ///     window on the correct screen. As of macOS Tahoe this AppKit defect has been fixed.
  /// - Parameter sender: The control sending the message; can be `nil`.
  override func showWindow(_ sender: Any?) {
    guard let window else { return }
    log("Showing window at \(window.frame)")
    let origin = window.frame.origin
    super.showWindow(sender)
    if #unavailable(macOS 26), Preference.bool(for: .enableWrongScreenWorkaround),
       NSScreen.screens.count > 1, window.frame.origin != origin {
      log("NSWindowController.showWindow changed origin from \(origin) to \(window.frame.origin)")
      if player.info.state == .loaded, Preference.bool(for: .fullScreenWhenOpen),
         !fsState.isFullscreen, !player.isInMiniPlayer {
        // PlayerCore.notifyWindowVideoSizeChanged will be toggling the window into full screen
        // mode. Merely resetting the origin works when NSWindow.toggleFullScreen is called.
        log("Resetting window origin to \(origin)")
        window.setFrameOrigin(origin)
      } else {
        // When not immediately toggling into full screen mode resetting the origin will not work
        // unless it is done in another task.
        log("Applying workaround for AppKit using the wrong screen")
        window.alphaValue = 0
        DispatchQueue.main.async {
          self.log("Resetting window origin to \(origin)")
          window.setFrameOrigin(origin)
          window.alphaValue = 1
        }
      }
    }
    resetCollectionBehavior()
    // update buffer indicator view
    bufferIndicatorView.update()
    // start tracking mouse event
    guard let cv = window.contentView else { return }
    if cv.trackingAreas.isEmpty {
      cv.addTrackingArea(NSTrackingArea(rect: cv.bounds,
                                        options: [.activeAlways, .enabledDuringMouseDrag, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                                        owner: self, userInfo: ["obj": 0]))
    }
    if playSlider.trackingAreas.isEmpty {
      playSlider.addTrackingArea(NSTrackingArea(rect: playSlider.bounds,
                                                options: [.activeAlways, .enabledDuringMouseDrag, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                                                owner: self, userInfo: ["obj": 1]))
    }
    // Track the thumbs on the progress bar representing the A-B loop points and treat them as part
    // of the slider.
    if playSlider.abLoopA.trackingAreas.count <= 1 {
      playSlider.abLoopA.addTrackingArea(NSTrackingArea(rect: playSlider.abLoopA.bounds, options:  [.activeAlways, .enabledDuringMouseDrag, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: ["obj": 1]))
    }
    if playSlider.abLoopB.trackingAreas.count <= 1 {
      playSlider.abLoopB.addTrackingArea(NSTrackingArea(rect: playSlider.abLoopB.bounds, options: [.activeAlways, .enabledDuringMouseDrag, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: ["obj": 1]))
    }

    // update timer
    updateTimer()
    // truncate middle for title
    if let attrTitle = titleTextField?.attributedStringValue.mutableCopy() as? NSMutableAttributedString, attrTitle.length > 0 {
      let p = attrTitle.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as! NSMutableParagraphStyle
      p.lineBreakMode = .byTruncatingMiddle
      attrTitle.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: attrTitle.length))
    }
  }

  func windowWillClose(_ notification: Notification) {
    shouldApplyInitialWindowSize = true
    lastSizedFileURL = nil
    lastSizedVideoSize = nil
    // Close PIP
    if pipStatus == .inPIP {
      exitPIP()
    }
    // stop playing
    if case .fullscreen(legacy: true, priorWindowedFrame: _) = fsState {
      restoreDockSettings()
      cameraHousingWindow?.orderOut(self)
      cameraHousingWindow = nil
    }
    player.stop()
    // stop tracking mouse event
    guard let w = self.window, let cv = w.contentView else { return }
    cv.trackingAreas.forEach(cv.removeTrackingArea)
    playSlider.trackingAreas.forEach(playSlider.removeTrackingArea)
    UserDefaults.standard.set(NSStringFromRect(window!.frame), forKey: "MainWindowLastPosition")
    // Reset default visibilities
    thumbnailPeekView.isHidden = true
    timePreviewView.isHidden = true

    player.events.emit(.windowWillClose)
  }

  // MARK: - Window delegate: Full screen

  func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? {
    return [window]
  }

  func customWindowsToExitFullScreen(for window: NSWindow) -> [NSWindow]? {
    return [window]
  }

  func window(_ window: NSWindow, startCustomAnimationToEnterFullScreenOn screen: NSScreen, withDuration duration: TimeInterval) {
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = duration
      window.animator().setFrame(screen.frame, display: true, animate: !Preference.bool(for: PK.disableAnimations))
    }, completionHandler: nil)
  }

  func window(_ window: NSWindow, startCustomAnimationToExitFullScreenWithDuration duration: TimeInterval) {
    if NSMenu.menuBarVisible() {
      NSMenu.setMenuBarVisible(false)
    }
    let priorWindowedFrame = fsState.priorWindowedFrame!

    NSAnimationContext.runAnimationGroup({ context in
      context.duration = duration
      window.animator().setFrame(priorWindowedFrame, display: true, animate: !Preference.bool(for: PK.disableAnimations))
    }, completionHandler: nil)

    NSMenu.setMenuBarVisible(true)
  }

  /// The window is about to enter full screen mode.
  ///
  /// The `NSWindowDelegate` method
  /// [windowWillEnterFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowwillenterfullscreen(_:))
  /// is called after the AppKit
  /// [toggleFullScreen](https://developer.apple.com/documentation/appkit/nswindow/togglefullscreen(_:))
  /// method has been called when the window is not in full screen mode. Prepare the window to start transitioning to full screen mode.
  /// - Attention: After altering this method you _must_ update the
  ///     [windowDidFailToEnterFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidfailtoenterfullscreen(_:))
  ///     method which is responsible for reverting changes made by this method should the transition to full screen mode fail.
  /// - Parameter notification: A notification named
  ///     [willEnterFullScreenNotification](https://developer.apple.com/documentation/appkit/nswindow/willenterfullscreennotification).
  func windowWillEnterFullScreen(_ notification: Notification) {
    log("Entering full screen mode")
    // When playback is paused the display link is stopped in order to avoid wasting energy on
    // needless processing. It must be running while transitioning to full screen mode.
    videoView.displayActive()
    interactiveMode.exit()

    liveText.clearAnalysis()

    // The crop is relative to a windowed frame, so it has to be removed before going full screen.
    clearCroppingVideo()

    // Set the appearance to match the theme so the titlebar matches the theme
    let iinaTheme = Preference.enum(for: .themeMaterial) as Preference.Theme
    window?.appearance = NSAppearance(iinaTheme: iinaTheme)

    // show titlebar
    titleBarView.update(hasOSC: oscPosition == .top, inFullScreen: true)
    standardWindowButtons.forEach { $0.alphaValue = 0 }
    titleTextField?.alphaValue = 0

    setWindowFloatingOnTop(false, updateOnTopStatus: false)

    thumbnailPeekView.isHidden = true
    timePreviewView.isHidden = true

    let isLegacyFullScreen = notification.name == .iinaLegacyFullScreen
    fsState.startAnimatingToFullScreen(legacy: isLegacyFullScreen, priorWindowedFrame: window!.frame)
    setWindowToolbar()
    fadeableViews.update()
  }

  /// The window has entered full screen mode.
  ///
  /// The `NSWindowDelegate` method
  /// [windowDidEnterFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidenterfullscreen(_:))
  /// is called after the transition into full screen mode has finished. Finish configuring the window for full screen mode.
  /// - Parameter notification: A notification named
  ///     [didEnterFullScreenNotification](https://developer.apple.com/documentation/appkit/nswindow/didenterfullscreennotification).
  func windowDidEnterFullScreen(_ notification: Notification) {
    log("Entered full screen mode")
    fsState.finishAnimating()

    titleTextField?.alphaValue = 1
    for view in standardWindowButtons {
      view.alphaValue = 1
      view.isHidden = false
    }
    window?.titlebarAppearsTransparent = true

    liveText.requestAnalysis()

    videoView.needsLayout = true
    videoView.layoutSubtreeIfNeeded()
    forceDraw("entered full screen mode")

    if Preference.bool(for: .blackOutMonitor) {
      blackOutOtherMonitors()
    }
    fadeableViews.update()

    if player.info.state == .paused {
      if Preference.bool(for: .playWhenEnteringFullScreen) {
        player.resume()
      } else {
        // When playback is paused the display link is stopped in order to avoid wasting energy on
        // needless processing. It must be running while transitioning to full screen mode. Now that
        // the transition has completed it can be stopped.
        videoView.displayIdle()
      }
    }

    player.touchBarSupport.toggleTouchBarEsc(enteringFullScr: true)

    updateWindowParametersForMPV()

    // Exit PIP if necessary
    if pipStatus == .inPIP {
      exitPIP()
    }

    additionalInfoView.update()
    player.events.emit(.windowFullscreenChanged, data: true)
    NotificationCenter.default.post(name: .iinaFullscreenChanged, object: nil, userInfo: ["enable": true])
  }

  /// Called if the window failed to enter full screen mode.
  ///
  /// The AppKit [toggleFullScreen](https://developer.apple.com/documentation/appkit/nswindow/togglefullscreen(_:))
  /// method can fail. If that happens while transitioning into full screen mode the `NWWindowDelegate` method
  /// [windowDidFailToEnterFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidfailtoenterfullscreen(_:))
  /// is called. When this happens the changes made by `windowWillEnterFullScreen` must be reverted.
  /// - Parameter window: The window that failed to enter to full screen mode.
  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    log("AppKit failed to enter full screen mode! Restoring previous windowed state", level: .warning)
    guard case .animating(let toFullscreen, let legacy, let priorWindowedFrame) = fsState,
            toFullscreen, !legacy else {
      // Must not occur! Represents an error in IINA or AppKit.
      log("Unable to restore windowed state: \(fsState)", level: .error)
      return
    }

    liveText.requestAnalysis()

    // Reset the full screen state to indicate exiting full screen mode so that finishAnimating
    // will correctly set the state to windowed.
    fsState = .animating(toFullscreen: false, legacy: legacy, priorWindowedFrame: priorWindowedFrame)
    fsState.finishAnimating()

    titleBarView.update(hasOSC: oscPosition == .top, inFullScreen: false)
    setWindowToolbar()
    fadeableViews.update()
    showUI()
    updateTimer()

    if player.info.state == .playing {
      setWindowFloatingOnTop(isOntop, updateOnTopStatus: false)
    }

    videoView.needsLayout = true
    videoView.layoutSubtreeIfNeeded()
    forceDraw("failed to enter full screen mode")

    if player.info.state.active {
      updateWindowParametersForMPV()
    }
  }

  /// The window is about to exit full screen mode.
  ///
  /// The `NSWindowDelegate` method [windowWillExitFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowwillexitfullscreen(_:))
  /// is called after the AppKit
  /// [toggleFullScreen](https://developer.apple.com/documentation/appkit/nswindow/togglefullscreen(_:))
  /// method has been called when the window is in full screen mode. Prepare the window to start transitioning to windowed mode.
  /// - Attention: After altering this method you _must_ update the
  ///     [windowDidFailToExitFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidfailtoexitfullscreen(_:))
  ///     method which is responsible for reverting changes made by this method should the transition to windowed mode fail.
  /// - Parameter notification: A notification named
  ///     [willExitFullScreenNotification](https://developer.apple.com/documentation/appkit/nswindow/willexitfullscreennotification).
  func windowWillExitFullScreen(_ notification: Notification) {
    log("Exiting full screen mode")
    // When playback is paused the display link is stopped in order to avoid wasting energy on
    // needless processing. It must be running while transitioning from full screen mode.
    videoView.displayActive()
    interactiveMode.exit()

    liveText.clearAnalysis()

    titleBarView.update(hasOSC: oscPosition == .top, inFullScreen: false)

    thumbnailPeekView.isHidden = true
    timePreviewView.isHidden = true
    additionalInfoView.isHidden = true

    fsState.startAnimatingToWindow()
    fadeableViews.update()
  }

  /// The window has left full screen mode.
  ///
  /// The `NSWindowDelegate` method
  /// [windowDidExitFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidexitfullscreen(_:))
  /// is called after the transition to windowed mode initiated by calling
  /// [toggleFullScreen](https://developer.apple.com/documentation/appkit/nswindow/togglefullscreen(_:))
  /// completes. Finish configuring IINA for windowed mode.
  /// - Important: The following unexpected sequence of calls from AppKit has been encountered:
  ///     - windowWillExitFullScreen
  ///     - windowDidFailToExitFullScreen
  ///     - windowDidExitFullScreen
  ///
  ///     As this AppKit behavior is very hard to trigger it is not entirely clear why is happening. The working assumption is that this
  ///     occurs when the app starts to terminate after failing to exit full screen mode. See issue
  ///     [#5368](https://github.com/iina/iina/issues/5368) for more details.
  /// - Parameter notification: A notification named
  ///     [didExitFullScreenNotification](https://developer.apple.com/documentation/appkit/nswindow/didexitfullscreennotification).
  func windowDidExitFullScreen(_ notification: Notification) {
    log("Exited full screen mode")

    if fsState.isFullscreen {
      // IINA should not be in full screen mode at this point. The fsState should indicate IINA is
      // animating to the windowed state. This happens when AppKit calls windowDidExitFullScreen
      // after having called windowDidFailToExitFullScreen. As we think this is triggered when the
      // app starts terminating we only change fsState to indicate IINA was animating to windowed
      // mode. If this is not done the call to finishAnimating below will trigger a fatal error.
      log("AppKit exited full screen mode without informing IINA", level: .warning)
      fsState.startAnimatingToWindow()
    }

    liveText.requestAnalysis()

    if Preference.bool(for: PK.disableAnimations) {
      // When animation is not used exiting full screen does not restore the previous size of the
      // window. Restore it now.
      window!.setFrame(fsState.priorWindowedFrame!, display: true, animate: false)
    }

    window?.titlebarAppearsTransparent = true

    fsState.finishAnimating()
    setWindowToolbar()
    fadeableViews.update()

    if Preference.bool(for: .blackOutMonitor) {
      removeBlackWindow()
    }

    if player.info.state == .paused {
      // When playback is paused the display link is stopped in order to avoid wasting energy on
      // needless processing. It must be running while transitioning from full screen mode. Now that
      // the transition has completed it can be stopped.
      videoView.displayIdle()
    }

    player.touchBarSupport.toggleTouchBarEsc(enteringFullScr: false)

    // Must not access mpv while it is asynchronously processing stop and quit commands.
    // See comments in windowWillExitFullScreen for details.
    guard player.info.state.active else { return }
    showUI()
    updateTimer()

    videoView.needsLayout = true
    videoView.layoutSubtreeIfNeeded()
    forceDraw("exited full screen mode")

    if Preference.bool(for: .pauseWhenLeavingFullScreen) && player.info.state == .playing {
      player.pause()
    }

    // restore ontop status
    if player.info.state == .playing {
      setWindowFloatingOnTop(isOntop, updateOnTopStatus: false)
    }

    resetCollectionBehavior()
    updateWindowParametersForMPV()

    player.events.emit(.windowFullscreenChanged, data: false)
    NotificationCenter.default.post(name: .iinaFullscreenChanged, object: nil, userInfo: ["enable": false])
  }

  /// Called if the window failed to exit full screen mode.
  ///
  /// The AppKit [toggleFullScreen](https://developer.apple.com/documentation/appkit/nswindow/togglefullscreen(_:))
  /// method can fail. If that happens while transitioning out of full screen mode the `NWWindowDelegate` method
  /// [windowDidFailToExitFullScreen](https://developer.apple.com/documentation/appkit/nswindowdelegate/windowdidfailtoexitfullscreen(_:))
  /// is called. When this happens the changes made by `windowWillExitFullScreen` must be reverted.
  /// - Parameter window: The window that failed to exit to full screen mode.
  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    log("AppKit failed to exit full screen mode! Restoring full screen state", level: .error)
    guard case .animating(let toFullscreen, let legacy, let priorWindowedFrame) = fsState,
            !toFullscreen, !legacy else {
      // Must not occur! Represents an error in IINA or AppKit.
      log("Unable to restore full screen state: \(fsState)", level: .error)
      return
    }

    liveText.requestAnalysis()

    // Reset the full screen state to indicate entering full screen mode so that finishAnimating
    // will correctly set the state to  full screen mode.
    fsState = .animating(toFullscreen: true, legacy: legacy, priorWindowedFrame: priorWindowedFrame)
    fsState.finishAnimating()

    titleBarView.update(hasOSC: oscPosition == .top, inFullScreen: true)
    setWindowToolbar()
    fadeableViews.update()
    showUI()
    updateTimer()

    additionalInfoView.update()

    videoView.needsLayout = true
    videoView.layoutSubtreeIfNeeded()
    forceDraw("failed to exit full screen mode")

    if player.info.state.active {
      updateWindowParametersForMPV()
    }
  }

  func toggleWindowFullScreen() {
    guard let window = self.window else { fatalError("make sure the window exists before animating") }

    switch fsState {
    case .windowed:
      guard !player.isInMiniPlayer else { return }
      if Preference.bool(for: .useLegacyFullScreen) {
        log("Will enter legacy full screen mode")
        self.legacyAnimateToFullscreen()
      } else {
        log("Requesting AppKit enter full screen mode")
        window.toggleFullScreen(self)
      }
    case let .fullscreen(legacy, oldFrame):
      if legacy {
        log("Will exit legacy full screen mode")
        self.legacyAnimateToWindowed(framePriorToBeingInFullscreen: oldFrame)
      } else {
        log("Requesting AppKit exit full screen mode")
        window.toggleFullScreen(self)
      }
    case let .animating(toFullscreen, legacy, _):
      let legacyAppKit = legacy ? "IINA" : "AppKit"
      let enteringExiting = toFullscreen ? "entering" : "exiting"
      log("""
        \(legacyAppKit) is currently \(enteringExiting) full screen mode, \
        ignoring request to toggle full screen mode
        """)
    }
  }

  private func restoreDockSettings() {
    log("Restoring dock settings")
    NSApp.presentationOptions.remove(.autoHideMenuBar)
    NSApp.presentationOptions.remove(.autoHideDock)
  }

  private func legacyAnimateToWindowed(framePriorToBeingInFullscreen: NSRect) {
    guard let window = self.window else { fatalError("make sure the window exists before animating") }

    // call delegate
    windowWillExitFullScreen(Notification(name: .iinaLegacyFullScreen))
    // stylemask
    window.styleMask.remove(.borderless)
    window.styleMask.insert(.resizable)
    window.styleMask.insert(.titled)
    registerWindowButtonsAsFadeable()
    window.hasShadow = true
    (window as! MainWindow).forceKeyAndMain = false
    window.level = .normal

    restoreDockSettings()
    // restore window frame and aspect ratio
    let videoSize = player.videoSizeForDisplay
    let aspectRatio = NSSize(width: videoSize.0, height: videoSize.1)
    let useAnimation = {
      // Animation causes lagging under the macOS Tahoe beta, so don't allow it for now.
      guard #unavailable(macOS 26) else { return false }
      return !Preference.bool(for: .disableAnimations)
    }()
    if useAnimation {
      // firstly resize to a big frame with same aspect ratio for better visual experience
      let aspectFrame = aspectRatio.shrink(toSize: window.frame.size).centeredRect(in: window.frame)
      window.setFrame(aspectFrame, display: true, animate: false)
    }
    // then animate to the original frame
    window.setFrame(framePriorToBeingInFullscreen, display: true, animate: useAnimation)
    setWindowAspectRatio(aspectRatio)
    cameraHousingWindow?.orderOut(self)
    cameraHousingWindow = nil
    // call delegate
    windowDidExitFullScreen(Notification(name: .iinaLegacyFullScreen))
  }

  /// Set the window frame and if needed view frames to appropriately use the full screen.
  ///
  /// For screens that contain a camera housing views will be adjusted to not use that area of the screen.
  private func setWindowFrameForLegacyFullScreen() {
    guard let window,
          let screen = window.screen ?? NSScreen.main else {return }

    let unusable = screen.safeAreaInsets.top
    let frame = NSRect(
      x: screen.frame.minX,
      y: screen.frame.minY,
      width: screen.frame.width,
      height: screen.frame.height - unusable,
    )

    let useAnimation = {
      // Animation causes lagging under the macOS Tahoe beta, so don't allow it for now.
      guard #unavailable(macOS 26) else { return false }
      return !Preference.bool(for: .disableAnimations)
    }()

    window.setFrame(frame, display: true, animate: useAnimation)

    if unusable > 0 {
      // Force black background in camera housing. Cannot extend the window frame
      // to cover the area because window background is white in light theme.
      let housingWindow = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false, screen: screen)
      housingWindow.backgroundColor = .black
      // the level must be exactly .mainMenu, otherwise the main menu will not show
      housingWindow.level = .mainMenu
      let cameraRect = NSRect(
        x: screen.frame.minX,
        y: screen.frame.maxY - unusable,
        width: screen.frame.width,
        height: unusable
      )
      housingWindow.setFrame(cameraRect, display: false)
      housingWindow.orderFront(self)
      self.cameraHousingWindow = housingWindow
    }
  }

  private func legacyAnimateToFullscreen() {
    guard let window = self.window else { fatalError("make sure the window exists before animating") }
    // call delegate
    windowWillEnterFullScreen(Notification(name: .iinaLegacyFullScreen))
    // stylemask
    window.styleMask.insert(.borderless)
    window.styleMask.remove(.resizable)
    window.styleMask.remove(.titled)
    window.hasShadow = false
    (window as! MainWindow).forceKeyAndMain = true
    window.level = .floating

    // cancel aspect ratio
    window.resizeIncrements = NSSize(width: 1, height: 1)
    // auto hide menubar and dock
    NSApp.presentationOptions.insert(.autoHideMenuBar)
    NSApp.presentationOptions.insert(.autoHideDock)
    // set window frame and in some cases content view frame
    setWindowFrameForLegacyFullScreen()

    // The volume slider and the toolbar views in the floating OSC will be detached and not shown in
    // the floating OSC if the window is too narrow. Once in full screen mode there is enough space
    // for the full OSC to be shown. Sometimes, but not always, the subview holding the pause/resume
    // and left/right buttons will not be centered after the OSC expands to full size. Forcing
    // layout corrects this. See issue #5244.
    if oscPosition == .floating {
      oscPlayControlView.needsLayout = true
    }

    // call delegate
    windowDidEnterFullScreen(Notification(name: .iinaLegacyFullScreen))
  }

  // MARK: - Window delegate: Size

  /// Returns an aspect ratio preserving standard frame for zooming.
  ///
  /// The frame provided by AppKit ignores the window's `aspectRatio` and the width reserved for
  /// docked sidebars, so the window would never actually reach it. AppKit would then consider the
  /// window as "not zoomed" every time, and a second double-click on the title bar could not
  /// restore the previous frame.
  func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
    guard loaded, !fsState.isFullscreen else { return newFrame }
    return zoomedWindowFrame(for: window) ?? newFrame
  }

  /// The largest frame the window can have while keeping the video area's aspect ratio.
  private func zoomedWindowFrame(for window: NSWindow) -> NSRect? {
    let screenFrame = (window.screen ?? NSScreen.main!).visibleFrame
    if Preference.unlockWindowAspectRatio {
      return screenFrame
    }
    let frame = window.frame
    // The window aspect ratio is "video aspect ratio widened by the docked sidebars", see
    // `windowAspectRatio(includingSidebarsFor:height:)`, so the inset has to be removed before
    // scaling the window up, otherwise the video area would end up wider than its aspect ratio.
    let inset = sidebarVideoInsets.values.reduce(0, +)
    guard frame.height > 0 else { return nil }
    let ratio = (frame.width - inset) / frame.height
    guard ratio > 0, ratio.isFinite else { return nil }
    let height = min(screenFrame.height, (screenFrame.width - inset) / ratio)
    guard height > 0, height.isFinite else { return nil }
    let size = NSSize(width: ratio * height + inset, height: height)
    return size.centeredRect(in: screenFrame).constrain(in: screenFrame)
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    guard loaded, let window else { return frameSize }
    // disable resizing in interactive mode, little benefit but complicates the layout logic
    if interactiveMode.isActive {
      return window.frame.size
    }
    if !window.inLiveResize {
      liveText.clearAnalysis()
    }
    if !isCroppingVideo, window.inLiveResize, NSEvent.modifierFlags.contains(.control) {
      // The delegate may be asked for a size before the live resize starts. The crop has to be
      // prepared here, otherwise the video aspect ratio would still resize the opposite border.
      beginCroppingVideo()
    }
    // `window.minSize` already includes the width a docked sidebar reserves, so the window cannot
    // be shrunk into the sidebar.
    let minSize = window.minSize
    if isCroppingVideo {
      // The picture is pinned in place by the crop, so the dragged border has to be able to move
      // independently of the other one. Enforcing the video aspect ratio here would resize the
      // other border as well, so only the minimum window size is kept.
      return NSSize(width: max(frameSize.width, minSize.width),
                    height: max(frameSize.height, minSize.height))
    }
    // Dragging a single border must only resize the window in that direction. AppKit keeps the
    // window's aspect ratio and would resize the other borders as well, so the other dimension is
    // kept at its current value. Holding Shift keeps the aspect ratio and resizes proportionally.
    // The borders are the ones recorded when the drag started: AppKit conforms the requested size
    // to the aspect ratio first, so the mouse ends up next to a single border on a corner drag.
    if window.inLiveResize, !NSEvent.modifierFlags.contains(.shift),
       let edges = liveResizeEdges, edges.rawValue.nonzeroBitCount == 1 {
      var size = frameSize
      if edges.contains(.left) || edges.contains(.right) {
        size.height = window.frame.height
      } else {
        size.width = window.frame.width
      }
      return NSSize(width: max(size.width, minSize.width),
                    height: max(size.height, minSize.height))
    }
    if frameSize.width < minSize.width || frameSize.height < minSize.height {
      // Returning a size below the minimum makes AppKit move the window origin to make room for it,
      // which is what pushed the docked sidebar off screen. Growing the requested size to the
      // minimum instead stops the window at the border it is dragged from.
      return currentWindowAspectRatio.grow(toSize: minSize)
    }
    return frameSize
  }

  func windowDidResize(_ notification: Notification) {
    guard loaded, let window else { return }
    if !window.inLiveResize && !cropDragging {
      liveText.requestAnalysis()
    }

    // update control bar position
    if oscPosition == .floating {
      oscFloatingView.updatePosition()
    }

    // AppKit derives the new origin from the size it asked for. When the size returned by
    // `windowWillResize` differs (single direction resize or stopped at the minimum size) the
    // window was moved, which made the picture jump around. Restoring the origin keeps the borders
    // that are not dragged in place.
    if window.inLiveResize, !isCroppingVideo, !cropDragging, let anchor = liveResizeAnchorFrame {
      var origin = window.frame.origin
      if liveResizeEdges?.contains(.left) == true, liveResizeEdges?.contains(.right) == false {
        origin.x = anchor.maxX - window.frame.width
      } else {
        origin.x = anchor.minX
      }
      if liveResizeEdges?.contains(.bottom) == true, liveResizeEdges?.contains(.top) == false {
        origin.y = anchor.maxY - window.frame.height
      } else {
        origin.y = anchor.minY
      }
      if origin != window.frame.origin {
        window.setFrameOrigin(origin)
      }
    }

    if isCroppingVideo {
      if window.inLiveResize || cropDragging {
        // The picture stays in place on the screen while the window moves over it, so the picture
        // has to be moved against the movement of the window's origin. Pulling the left border
        // inwards moves the origin to the right and hides the left part of the picture.
        if let previousFrame = cropPreviousFrame {
          cropOffsetLeft -= window.frame.minX - previousFrame.minX
          cropOffsetBottom -= window.frame.minY - previousFrame.minY
        }
        cropPreviousFrame = window.frame
      }
      applyCroppingToVideo()
    }

    player.events.emit(.windowResized, data: window.frame)
  }

  func windowWillStartLiveResize(_ notification: Notification) {
    videoView.videoLayer.inLiveResize = true
    liveText.clearAnalysis()
    // AppKit reports a live resize for the animated `setFrame` calls it runs during the full screen
    // transitions as well, even though no mouse button is held then. Only a real border drag may be
    // tracked: recording the animation would keep restoring the window origin to the frame the
    // animation started from, which left the window in the wrong place when the animation ended.
    guard !isAnimatingWindowFrame, NSEvent.pressedMouseButtons != 0 else { return }
    liveResizeAnchorFrame = window?.frame
    if let window {
      liveResizeEdges = borderEdges(at: window.convertPoint(fromScreen: NSEvent.mouseLocation),
                                    margin: 30)
    }

    // Holding Control while dragging a window border crops the picture instead of scaling it.
    // Once a crop exists, a drag without Control keeps working on it, so that pulling the border
    // back out gradually reveals the hidden part of the picture again.
    let controlDown = NSEvent.modifierFlags.contains(.control)
    if controlDown || isCroppingVideo {
      beginCroppingVideo()
    }
  }

  // resize framebuffer in videoView after resizing.
  func windowDidEndLiveResize(_ notification: Notification) {
    liveResizeAnchorFrame = nil
    liveResizeEdges = nil
    // Must not access mpv while it is asynchronously processing stop and quit commands.
    // See comments in windowWillExitFullScreen for details.
    guard player.info.state.active else { return }
    videoView.videoLayer.inLiveResize = false
    // Skip updating while in full-screen animation. They are updated when the animation ends.
    if !fsState.isAnimatingToNativeFullScreen {
      updateWindowParametersForMPV()
    }
    liveText.requestAnalysis()

    cropPreviousFrame = nil
    if isCroppingVideo {
      // The crop is kept after the drag so the picture stays pinned where the user left it. Pulling
      // any border back out later reveals the hidden part of the picture again.
      unlockAspectRatioForCropping()
      applyCroppingToVideo()
      finishCroppingVideoIfNeeded()
    } else {
      restoreAspectRatioAfterCropping()
    }
  }

  func windowDidChangeBackingProperties(_ notification: Notification) {
    if let oldScale = (notification.userInfo?[NSWindow.oldScaleFactorUserInfoKey] as? NSNumber)?.doubleValue,
      oldScale != Double(window!.backingScaleFactor) {
      videoView.videoLayer.contentsScale = window!.backingScaleFactor
    }
  }

  override func windowDidChangeScreen(_ notification: Notification) {
    super.windowDidChangeScreen(notification)

    player.events.emit(.windowScreenChanged)
  }

  // MARK: - Window delegate: Activeness status
  func windowDidMove(_ notification: Notification) {
    guard loaded, let window else { return }
    player.events.emit(.windowMoved, data: window.frame)
  }

  func windowDidBecomeKey(_ notification: Notification) {
    window!.makeFirstResponder(window!)
    if Preference.bool(for: .pauseWhenInactive) && isPausedDueToInactive {
      player.resume()
      isPausedDueToInactive = false
    }
  }

  func windowDidResignKey(_ notification: Notification) {
    // keyWindow is nil: The whole app is inactive
    // keyWindow is another MainWindow: Switched to another video window
    if NSApp.keyWindow == nil ||
      (NSApp.keyWindow?.windowController is MainWindowController ||
        (NSApp.keyWindow?.windowController is MiniPlayerWindowController && NSApp.keyWindow?.windowController != player.miniPlayer)) {
      if Preference.bool(for: .pauseWhenInactive), player.info.state == .playing {
        player.pause()
        isPausedDueToInactive = true
      }
    }
  }

  override func windowDidBecomeMain(_ notification: Notification) {
    super.windowDidBecomeMain(notification)

    if fsState.isFullscreen && Preference.bool(for: .blackOutMonitor) {
      blackOutOtherMonitors()
    }
    player.events.emit(.windowMainStatusChanged, data: true)
  }

  override func windowDidResignMain(_ notification: Notification) {
    super.windowDidResignMain(notification)
    if Preference.bool(for: .blackOutMonitor) {
      removeBlackWindow()
    }
    player.events.emit(.windowMainStatusChanged, data: false)
  }

  func windowWillMiniaturize(_ notification: Notification) {
    if Preference.bool(for: .pauseWhenMinimized), player.info.state == .playing {
      isPausedDueToMiniaturization = true
      player.pause()
    }
  }

  func windowDidMiniaturize(_ notification: Notification) {
    if Preference.bool(for: .togglePipByMinimizingWindow) && (!Preference.bool(for: .togglePipByMinimizingWindowForVideoOnly) ||  player.info.isAudio == .notAudio) && !isWindowMiniaturizedDueToPip {
      enterPIP()
    }
    player.events.emit(.windowMiniaturized)
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    if Preference.bool(for: .pauseWhenMinimized) && isPausedDueToMiniaturization {
      player.resume()
      isPausedDueToMiniaturization = false
    }
    if Preference.bool(for: .togglePipByMinimizingWindow) && (!Preference.bool(for: .togglePipByMinimizingWindowForVideoOnly) ||  player.info.isAudio == .notAudio) && !isWindowMiniaturizedDueToPip {
      exitPIP()
    }
    player.events.emit(.windowDeminiaturized)
  }

  // MARK: - UI: Show / Hide

  @objc func hideUIAndCursor() {
    // don't hide UI when dragging control bar
    if oscFloatingView.isDragging { return }
    hideUI()
    NSCursor.setHiddenUntilMouseMoves(true)
  }

  func hideUI(force: Bool = false) {
    // Don't hide UI when in PIP
    guard pipStatus == .notInPIP || animationState == .hidden else {
      return
    }
    // Don't hide UI when auto hide control bar is disabled
    guard force || Preference.bool(for: .enableControlBarAutoHide) else { return }

    animationState = .willHide
    player.refreshSyncUITimer()
    fadeableViews.forEach { (v) in
      v.isHidden = false
    }
    NSAnimationContext.runAnimationGroup({ (context) in
      context.duration = AccessibilityPreferences.adjustedDuration(UIAnimationDuration)
      fadeableViews.forEach { (v) in
        v.animator().alphaValue = 0
      }
      if !self.fsState.isFullscreen {
        titleTextField?.animator().alphaValue = 0
      }
    }) {
      // if no interrupt then hide animation
      if self.animationState == .willHide {
        self.fadeableViews.forEach { (v) in
          if let btn = v as? NSButton, self.standardWindowButtons.contains(btn) {
            v.alphaValue = 1e-100
          } else {
            v.isHidden = true
          }
        }
        self.animationState = .hidden
      }
    }
  }

  func showUI() {
    if player.disableUI { return }
    guard !liveText.isActive, !interactiveMode.isActive else { return }
    animationState = .willShow
    fadeableViews.forEach { (v) in
      v.isHidden = false
    }
    // The OSC may not have been updated while it was hidden to avoid wasting energy. Make sure it
    // is up to date.
    player.refreshSyncUITimer()
    standardWindowButtons.forEach { $0.isEnabled = true }
    NSAnimationContext.runAnimationGroup({ (context) in
      context.duration = AccessibilityPreferences.adjustedDuration(UIAnimationDuration)
      fadeableViews.forEach { (v) in
        v.animator().alphaValue = 1
      }
      if !fsState.isFullscreen {
        titleTextField?.animator().alphaValue = 1
      }
    }) {
      // if no interrupt then hide animation
      if self.animationState == .willShow {
        self.animationState = .shown
      }
    }
  }

  // MARK: - UI: Show / Hide Timer

  func updateTimer() {
    destroyTimer()
    createTimer()
  }

  private func destroyTimer() {
    // if timer exist, destroy first
    if hideControlTimer != nil {
      hideControlTimer!.invalidate()
      hideControlTimer = nil
    }
  }

  private func createTimer() {
    // create new timer
    let timeout = Preference.float(for: .controlBarAutoHideTimeout)
    hideControlTimer = Timer.scheduledTimer(timeInterval: TimeInterval(timeout), target: self, selector: #selector(self.hideUIAndCursor), userInfo: nil, repeats: false)
  }

  // MARK: - UI: Title

  @objc
  override func updateTitle() {
    if player.info.isNetworkResource {
      window?.representedURL = nil
      window?.title = player.getMediaTitle()
    } else {
      window?.representedURL = player.info.currentURL
      // Workaround for issue #3543, IINA crashes reporting:
      // NSInvalidArgumentException [NSNextStepFrame _displayName]: unrecognized selector
      // When running on an M1 under Big Sur and using legacy full screen.
      //
      // Changes in Big Sur broke the legacy full screen feature. The MainWindowController method
      // legacyAnimateToFullscreen had to be changed to get this feature working again. Under
      // Big Sur that method now calls "window.styleMask.remove(.titled)". Removing titled from the
      // style mask causes the AppKit method NSWindow.setTitleWithRepresentedFilename to trigger the
      // exception listed above. This appears to be a defect in the Cocoa framework. The window's
      // title can still be set directly without triggering the exception. The problem seems to be
      // isolated to the setTitleWithRepresentedFilename method, possibly only when running on an
      // Apple Silicon based Mac. Based on the Apple documentation setTitleWithRepresentedFilename
      // appears to be a convenience method. As a workaround for the issue directly set the window
      // title.
      //
      // This problem has been reported to Apple as:
      // "setTitleWithRepresentedFilename throws NSInvalidArgumentException: NSNextStepFrame _displayName"
      // Feedback number FB9789129
      if Preference.bool(for: .useLegacyFullScreen) {
        window?.title = player.info.currentURL?.lastPathComponent ?? ""
      } else {
        window?.setTitleWithRepresentedFilename(player.info.currentURL?.path ?? "")
      }
    }
    titleBarView?.updateTitle()

    // Sometimes the doc icon may not be available, eg. when opened an online video.
    // We should try to add it every time when window title changed.
    if let docIcon = window?.standardWindowButton(.documentIconButton) {
      fadeableViews.add(docIcon) { [unowned self] in
        fsState == .windowed ? .auto : .alwaysShown
      }
    }
  }

  // MARK: - UI: OSD

  /// Show a message in the on screen display.
  /// - Parameters:
  ///   - message: The `OSDMessage` to display.
  ///   - autoHide: If `true` (the default) the message will be hidden after a timeout.
  ///   - forcedTimeout: Timeout after which the message will be hidden (overrides user configured timeout).
  ///   - accessoryView: Custom view to display (if not supplied normal OSD views are used).
  ///   - context: Additional information associated with the message.
  /// - Attention: Do not call `displayOSD` directly, call `PlayerCore.sendOSD` instead.
  /// - Important: As per Apple's [Internationalization and Localization Guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPInternational/SupportingRight-To-LeftLanguages/SupportingRight-To-LeftLanguages.html)
  ///     timeline indicators should not flip in a right-to-left language. Thus OSD messages referencing a position within the video
  ///     must always use a left to right layout.
  func displayOSD(_ message: OSDMessage, autoHide: Bool = true, forcedTimeout: Float? = nil, accessoryView: NSView? = nil, context: Any? = nil) {
    guard player.displayOSD || message.alwaysEnabled, !isShowingPersistentOSD else { return }

    if hideOSDTimer != nil {
      hideOSDTimer!.invalidate()
      hideOSDTimer = nil
    }
    if osdAnimationState != .shown {
      osdAnimationState = .shown  /// set this before calling `refreshSyncUITimer()`
      player.refreshSyncUITimer()
    } else {
      osdAnimationState = .shown
    }

    osdView.updateViews(fromMessage: message, player: player)

    osdView.alphaValue = 1
    osdView.isHidden = false
    osdView.layoutSubtreeIfNeeded()

    if let accessoryView {
      isShowingPersistentOSD = true
      if context != nil {
        osdContext = context
      }

      let heightConstraint = NSLayoutConstraint(item: accessoryView, attribute: .height, relatedBy: .greaterThanOrEqual, toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 300)
      heightConstraint.priority = .defaultLow
      heightConstraint.isActive = true

      osdView.addAccessoryView(accessoryView)

      // enlarge window if too small
      let winFrame = window!.frame
      var newFrame = winFrame
      if (winFrame.height < 300) {
        newFrame = winFrame.centeredResize(to: winFrame.size.satisfyMinSizeWithSameAspectRatio(NSSize(width: 500, height: 300)))
      }

      accessoryView.wantsLayer = true
      accessoryView.layer?.opacity = 0

      NSAnimationContext.runAnimationGroup({ context in
        context.duration = AccessibilityPreferences.adjustedDuration(0.3)
        context.allowsImplicitAnimation = true
        window!.setFrame(newFrame, display: true)
        osdView.layoutSubtreeIfNeeded()
      }, completionHandler: {
        accessoryView.layer?.opacity = 1
      })
    }

    if autoHide {
      let timeout = forcedTimeout ?? Preference.float(for: .osdAutoHideTimeout)
      hideOSDTimer = Timer.scheduledTimer(timeInterval: TimeInterval(timeout), target: self, selector: #selector(self.hideOSD), userInfo: nil, repeats: false)
    }
  }

  @objc
  func hideOSD() {
    NSAnimationContext.runAnimationGroup({ (context) in
      self.osdAnimationState = .willHide
      context.duration = OSDAnimationDuration
      osdView.animator().alphaValue = 0
    }) {
      if self.osdAnimationState == .willHide {
        self.osdAnimationState = .hidden
        self.osdView.isHidden = true
        self.osdView.removeAccessoryView()
      }
    }
    isShowingPersistentOSD = false
    osdContext = nil
    player.refreshSyncUITimer()
  }

  // MARK: - UI: Interactive mode

  /// This will either show & position, or hide, as appropriate, `thumbnailPeekView` and/or `timePreviewView`.
  private func refreshSeekTimeAndThumbnail(from event: NSEvent) {
    let isCoveredByOSD = !osdView.isHidden && event.inAnyOf([osdView])
    let isCoveredBySidebar = sidebars.isEventCoveringVisibleSidebar(event)
    if !player.disableUI,
       !playSlider.isHiddenOrHasHiddenAncestor,
       event.inAnyOf([playSlider]),
       !isCoveredByOSD, !isCoveredBySidebar {
      updateTimePreviewAndThumbnail(event.locationInWindow)
    } else {
      thumbnailPeekView.isHidden = true
      timePreviewView.isHidden = true
    }
  }

  /// Determine if the thumbnail preview can be shown above the progress bar in the on screen controller..
  ///
  /// Normally the OSC's thumbnail preview is shown above the progress bar. This is the preferred location. However the
  /// thumbnail preview extends beyond the frame of the OSC. If the OSC is near the top of the window this could result
  /// in the thumbnail extending outside of the window resulting in clipping. This method checks if there is room for the
  /// thumbnail to fully fit in the window. Otherwise the thumbnail must be displayed below the OSC's progress bar.
  /// - Parameter topOfThumbnail: The y-coordinate of the top of the thumbnail when shown above the progress bar.
  /// - Returns: `true` if the thumbnail can be shown above the progress bar, `false` otherwise.
  private func canShowThumbnailAbove(topOfThumbnail: Double) -> Bool {
    guard oscPosition != .bottom else { return true }
    guard oscPosition != .top else { return false }
    // The layout preference for the on screen controller is set to the default floating layout.
    // Must insure the top of the thumbnail would be below the top of the window.
    // Normally the height of the usable area of the window can be obtained from the content
    // layout. But when the legacy full screen preference is enabled the layout height may be
    // larger than the content view if the display contains a camera housing. Use the lower of
    // the two heights.
    let windowContentHeight = min(window!.contentLayoutRect.height, window!.contentView!.frame.height)
    return topOfThumbnail <= windowContentHeight
  }

  // MARK: - UI: Window size / aspect

  private var currentWindowAspectRatio: NSSize {
    guard let window else { return .zero }
    return Preference.unlockWindowAspectRatio ? window.frame.size : window.aspectRatio
  }

  /// Window aspect ratio matching the video, widened by the width reserved for docked sidebars.
  private func windowAspectRatio(includingSidebarsFor videoAspect: NSSize, height: CGFloat) -> NSSize {
    let inset = sidebarVideoInsets.values.reduce(0, +)
    guard inset > 0, height > 0, videoAspect.width > 0, videoAspect.height > 0 else {
      return videoAspect
    }
    return NSSize(width: videoAspect.width / videoAspect.height * height + inset, height: height)
  }

  private func setWindowAspectRatio(_ aspectRatio: NSSize) {
    guard let window else { return }
    if Preference.unlockWindowAspectRatio {
      window.aspectRatio = .zero
      window.resizeIncrements = .init(width: 1, height: 1)
    } else {
      let ratio = windowAspectRatio(includingSidebarsFor: aspectRatio,
                                    height: max(window.frame.height, 1))
      window.aspectRatio = ratio
    }
  }

  // MARK: - UI: Cropping the video with a Control + border drag

  /// Width of the picture in points while a Control + border drag keeps it pinned in place. When
  /// this is `nil` the picture scales together with the window, which is the normal behavior.
  private var cropLockedWidth: CGFloat?
  /// Offset of the pinned picture from the left and bottom edge of the video area. Keeping them
  /// constant while the window is resized keeps the picture in place on the screen.
  private var cropOffsetLeft: CGFloat = 0
  private var cropOffsetBottom: CGFloat = 0
  /// Factor by which mpv enlarges the picture beyond the size that fits the video area, caused by
  /// the zoom and panscan settings. The crop keeps it unchanged so the pinned picture keeps the
  /// size it is displayed at.
  private var cropZoomFactor: CGFloat = 1
  /// Window frame of the previous resize step. The movement of the window's origin tells how the
  /// picture has to be moved to stay in place.
  private var cropPreviousFrame: NSRect?
  /// Window frame at the start of a live resize. AppKit moves the window origin when the size
  /// returned by `windowWillResize` differs from the size it asked for, so the origin is restored
  /// afterwards to keep the borders that are not dragged in place.
  private var liveResizeAnchorFrame: NSRect?
  /// Borders the mouse grabbed when the live resize started. AppKit conforms the requested size to
  /// the window's aspect ratio before asking for it, so the mouse position during the drag cannot
  /// tell which borders are dragged: on a corner drag it ends up next to a single border. The
  /// grabbed borders are therefore recorded once, when the drag starts, and used for the whole
  /// drag.
  private var liveResizeEdges: CropBorderEdges?
  /// `true` while a window frame animation started by IINA itself is running.
  ///
  /// AppKit reports a live resize for such an animation, even though the user is not dragging a
  /// border. A double click on the title bar keeps the mouse button pressed while the zoom
  /// animation runs, so the mouse button state alone cannot tell the two apart.
  private var isAnimatingWindowFrame = false
  /// Difference between the window frame and the video container. It does not change while the
  /// window is resized, so the container size can be derived from the window frame.
  private var cropViewInset: NSSize = .zero
  /// `true` when the window's aspect ratio was unlocked by this crop.
  private var cropUnlockedAspectRatio = false
  /// `true` while a border drag started by Control is moving the window borders.
  private var cropDragging = false
  /// Borders of the window that a crop drag moves.
  private struct CropBorderEdges: OptionSet {
    let rawValue: Int
    static let left = CropBorderEdges(rawValue: 1 << 0)
    static let right = CropBorderEdges(rawValue: 1 << 1)
    static let top = CropBorderEdges(rawValue: 1 << 2)
    static let bottom = CropBorderEdges(rawValue: 1 << 3)
  }
  /// mpv display settings replaced by the crop, restored when the crop is removed.
  private var cropSavedMPVSettings: (alignX: Double, alignY: Double, scaleX: Double, scaleY: Double,
                                    panX: Double, panY: Double, recenter: Bool)?

  /// `true` when the video is cropped by a Control + border drag.
  var isCroppingVideo: Bool {
    cropLockedWidth != nil
  }

  /// Starts a border drag that crops the video when the user Control + clicks on a window border.
  ///
  /// Control turns a click into a right click, which would pop up the context menu, so the drag is
  /// handled here instead of letting AppKit resize the window: the dragged border follows the
  /// pointer while the picture stays in place and is only masked by the window.
  ///
  /// - Returns: `true` if the event started a crop drag and must not be handled any further.
  func startControlCropDrag(for event: NSEvent) -> Bool {
    guard loaded, let window, !fsState.isFullscreen, !interactiveMode.isActive,
          window.styleMask.contains(.resizable),
          event.modifierFlags.contains(.control),
          event.type == .leftMouseDown || event.type == .rightMouseDown,
          event.clickCount <= 1, let edges = borderEdges(at: event.locationInWindow)
    else { return false }
    beginCroppingVideo()
    guard isCroppingVideo else { return false }
    log("Control + click on window border starts cropping the video")
    dragCropBorder(edges: edges)
    return true
  }

  /// Borders of the window the given point in window coordinates is close to. A point on a corner
  /// is close to two borders.
  private func borderEdges(at point: NSPoint, margin: CGFloat = 8) -> CropBorderEdges? {
    guard let window else { return nil }
    let size = window.frame.size
    var edges: CropBorderEdges = []
    if point.x <= margin { edges.insert(.left) }
    if point.x >= size.width - margin { edges.insert(.right) }
    if point.y <= margin { edges.insert(.bottom) }
    if point.y >= size.height - margin { edges.insert(.top) }
    return edges.isEmpty ? nil : edges
  }

  /// Moves the dragged borders of the window until the mouse button is released. The other borders
  /// stay in place, which is what a plain border drag does as well.
  private func dragCropBorder(edges: CropBorderEdges) {
    guard let window else { return }
    let startFrame = window.frame
    let startMouse = NSEvent.mouseLocation
    // The crop is already active here, so this applies the halved minimum that lets the window
    // shrink further than the normal minimum while cropping.
    updateWindowMinSizeForSidebars()
    // `window.minSize` includes the width a docked sidebar reserves, so the video area cannot be
    // cropped away until only the sidebar is left.
    let minSize = window.minSize
    let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
    cropDragging = true
    videoView.videoLayer.inLiveResize = true
    liveText.clearAnalysis()

    let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .rightMouseDragged,
                                       .leftMouseUp, .rightMouseUp]
    while let event = NSApp.nextEvent(matching: mask, until: .distantFuture,
                                      inMode: .eventTracking, dequeue: true) {
      if event.type == .leftMouseUp || event.type == .rightMouseUp { break }
      let mouse = NSEvent.mouseLocation
      let dx = mouse.x - startMouse.x
      let dy = mouse.y - startMouse.y
      var frame = startFrame
      if edges.contains(.left) {
        frame.origin.x = min(startFrame.minX + dx, startFrame.maxX - minSize.width)
        frame.size.width = startFrame.maxX - frame.origin.x
      } else if edges.contains(.right) {
        frame.size.width = max(startFrame.width + dx, minSize.width)
      }
      if edges.contains(.bottom) {
        frame.origin.y = min(startFrame.minY + dy, startFrame.maxY - minSize.height)
        frame.size.height = startFrame.maxY - frame.origin.y
      } else if edges.contains(.top) {
        frame.size.height = max(startFrame.height + dy, minSize.height)
      }
      if let visibleFrame {
        // Keep the whole window on screen so a docked sidebar cannot be cropped out of it.
        frame = frame.constrain(in: visibleFrame)
      }
      window.setFrame(frame, display: true)
    }

    cropDragging = false
    cropPreviousFrame = nil
    videoView.videoLayer.inLiveResize = false
    if player.info.state.active {
      updateWindowParametersForMPV()
    }
    liveText.requestAnalysis()
    // The aspect ratio is unlocked only after the drag has ended. Changing it while AppKit is
    // resizing the window makes AppKit trap in `-[NSWindow _adjustNeedsDisplayRegionForNewFrame:]`.
    unlockAspectRatioForCropping()
    applyCroppingToVideo()
    finishCroppingVideoIfNeeded()
  }

  /// Prepares a live resize of the window to crop the video. The size the picture has at that
  /// moment becomes the reference size that is kept while the border is dragged inwards.
  private func beginCroppingVideo() {
    guard loaded, let window, !fsState.isFullscreen, player.info.state.active,
          let videoAspect = videoDisplayAspect else { return }
    let viewSize = videoViewContainer.frame.size
    guard viewSize.width > 1, viewSize.height > 1 else { return }

    cropViewInset = NSSize(width: window.frame.width - viewSize.width,
                           height: window.frame.height - viewSize.height)
    cropPreviousFrame = window.frame

    if cropLockedWidth == nil {
      // The picture starts out at the size and position it is displayed at, so pulling a border
      // inwards keeps it in place and only hides a part of the picture.
      let fit = fittedVideoSize(in: viewSize, aspect: videoAspect)
      cropLockedWidth = fit.width
      cropOffsetLeft = (viewSize.width - fit.width) / 2
      cropOffsetBottom = (viewSize.height - fit.height) / 2
      cropZoomFactor = 1
      pinPictureAtDisplayedRect(in: viewSize, fit: fit)
      cropSavedMPVSettings = (player.mpv.getDouble(MPVOption.Video.videoAlignX),
                              player.mpv.getDouble(MPVOption.Video.videoAlignY),
                              player.mpv.getDouble(MPVOption.Video.videoScaleX),
                              player.mpv.getDouble(MPVOption.Video.videoScaleY),
                              player.mpv.getDouble(MPVOption.Video.videoPanX),
                              player.mpv.getDouble(MPVOption.Video.videoPanY),
                              player.mpv.getFlag(MPVOption.Video.videoRecenter))
    }
    applyCroppingToVideo()
  }

  /// Pins the picture at the reference size and hides the part of it that does not fit into the
  /// window any more.
  ///
  /// While the window is large enough the picture keeps scaling with it, which is the normal
  /// behavior. Once the window gets smaller than the picture, the picture stops being scaled down
  /// and is only masked by the window, which turns the window into a viewfinder over the picture.
  private func applyCroppingToVideo() {
    guard let videoAspect = videoDisplayAspect, player.info.state.active,
          let lockedWidth = cropLockedWidth else { return }
    let viewSize = estimatedVideoViewSize
    guard viewSize.width > 1, viewSize.height > 1 else { return }
    let fit = fittedVideoSize(in: viewSize, aspect: videoAspect)
    // Size the picture has when mpv scales it on its own, which includes the zoom settings.
    let naturalWidth = fit.width * cropZoomFactor

    if naturalWidth > lockedWidth + 0.5 {
      // The window is large enough to show the whole picture again, so the picture follows the
      // window like it does without a crop and is centered in it.
      cropLockedWidth = naturalWidth
      cropOffsetLeft = (viewSize.width - naturalWidth) / 2
      cropOffsetBottom = (viewSize.height - naturalWidth / videoAspect) / 2
    }

    let pictureWidth = cropLockedWidth!
    let pictureHeight = pictureWidth / videoAspect
    // Scale relative to the size mpv would use on its own, so the picture is only scaled when it
    // has to be kept at a size other than the one mpv would choose. Both directions use the same
    // factor to keep the aspect ratio.
    let scale = naturalWidth > 0.5 ? pictureWidth / naturalWidth : 1

    // mpv places the picture in the window with `align`: -1 puts the start of the picture at the
    // start of the window, 1 puts its end there, and 0 centers the free space around it. The offset
    // of the picture maps linearly onto the free space, which covers both hiding a part of a
    // picture that is larger than the window and moving it inside a window that is larger than it.
    // The alignment cannot move the picture out of the window, so the part of the offset that goes
    // beyond the window is added as a pan, which shifts the picture out of the window.
    //
    // The offsets are measured from the left and bottom edge of the video area, but mpv measures
    // from the top, so the vertical values are negated.
    let freeX = viewSize.width - pictureWidth
    let freeY = viewSize.height - pictureHeight
    let (alignX, panX) = alignmentAndPan(offset: cropOffsetLeft, freeSpace: freeX, pictureSize: pictureWidth)
    let (alignY, panY) = alignmentAndPan(offset: cropOffsetBottom, freeSpace: freeY, pictureSize: pictureHeight)

    player.mpv.setDouble(MPVOption.Video.videoScaleX, Double(scale), level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoScaleY, Double(scale), level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoAlignX, Double(alignX), level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoAlignY, Double(-alignY), level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoPanX, Double(panX), level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoPanY, Double(-panY), level: .verbose)
    // Recentering would pull the picture back to the center of an axis that has room for it, which
    // would move the part of the picture that is kept in place.
    player.mpv.setFlag(MPVOption.Video.videoRecenter, false, level: .verbose)
    // mpv may reset the alignment on the next frame, so the picture is redrawn from this state.
    videoView.videoLayer.update(force: true)
  }

  /// Removes the crop and lets the picture scale with the window again.
  private func clearCroppingVideo() {
    guard isCroppingVideo else { return }
    log("Clearing video crop")
    cropLockedWidth = nil
    cropOffsetLeft = 0
    cropOffsetBottom = 0
    cropZoomFactor = 1
    cropPreviousFrame = nil
    cropViewInset = .zero
    if player.info.state.active {
      let saved = cropSavedMPVSettings ?? (alignX: 0, alignY: 0, scaleX: 1, scaleY: 1,
                                           panX: 0, panY: 0, recenter: false)
      player.mpv.setDouble(MPVOption.Video.videoScaleX, saved.scaleX, level: .verbose)
      player.mpv.setDouble(MPVOption.Video.videoScaleY, saved.scaleY, level: .verbose)
      player.mpv.setDouble(MPVOption.Video.videoAlignX, saved.alignX, level: .verbose)
      player.mpv.setDouble(MPVOption.Video.videoAlignY, saved.alignY, level: .verbose)
      player.mpv.setDouble(MPVOption.Video.videoPanX, saved.panX, level: .verbose)
      player.mpv.setDouble(MPVOption.Video.videoPanY, saved.panY, level: .verbose)
      player.mpv.setFlag(MPVOption.Video.videoRecenter, saved.recenter, level: .verbose)
      videoView.videoLayer.update(force: true)
    }
    cropSavedMPVSettings = nil
    restoreAspectRatioAfterCropping()
    // The halved minimum was only in effect while cropping, so it goes back to the normal one now.
    updateWindowMinSizeForSidebars()
  }

  /// A crop is made for one video only, so a file loaded later into the same window must start
  /// without it. Otherwise the new picture keeps the scale, alignment and pan the crop set for the
  /// previous video and is shown zoomed and shifted.
  ///
  /// The crop state can also outlive a session: mpv stores the properties it changes (scale,
  /// alignment, pan) in the watch later file, so reopening a video that was cropped once would
  /// restore those values before this file finishes loading. That is why the mpv properties are
  /// checked against their defaults instead of relying on the crop flags of this session, and reset
  /// whenever they differ. Once reset, mpv writes only non-default values back to the watch later
  /// file, so a poisoned file heals itself after being opened once.
  func resetCropForNewFile() {
    cropLockedWidth = nil
    cropOffsetLeft = 0
    cropOffsetBottom = 0
    cropZoomFactor = 1
    cropPreviousFrame = nil
    cropViewInset = .zero
    cropSavedMPVSettings = nil
    cropUnlockedAspectRatio = false
    // Dropping the crop restores the normal minimum, which the halved one replaced while cropping.
    updateWindowMinSizeForSidebars()
    guard player.info.state.active else { return }
    let scaleX = player.mpv.getDouble(MPVOption.Video.videoScaleX)
    let scaleY = player.mpv.getDouble(MPVOption.Video.videoScaleY)
    let alignX = player.mpv.getDouble(MPVOption.Video.videoAlignX)
    let alignY = player.mpv.getDouble(MPVOption.Video.videoAlignY)
    let panX = player.mpv.getDouble(MPVOption.Video.videoPanX)
    let panY = player.mpv.getDouble(MPVOption.Video.videoPanY)
    let isUncropped = abs(scaleX - 1) < 0.0001 && abs(scaleY - 1) < 0.0001
      && abs(alignX) < 0.0001 && abs(alignY) < 0.0001
      && abs(panX) < 0.0001 && abs(panY) < 0.0001
    guard !isUncropped else { return }
    log("Resetting the video transform left by an earlier crop")
    player.mpv.setDouble(MPVOption.Video.videoScaleX, 1, level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoScaleY, 1, level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoAlignX, 0, level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoAlignY, 0, level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoPanX, 0, level: .verbose)
    player.mpv.setDouble(MPVOption.Video.videoPanY, 0, level: .verbose)
    player.mpv.setFlag(MPVOption.Video.videoRecenter, false, level: .verbose)
    videoView.videoLayer.update(force: true)
  }

  /// Removes the crop once the window is large enough to show the whole picture again, so that the
  /// picture goes back to scaling with the window instead of staying pinned.
  private func finishCroppingVideoIfNeeded() {
    guard let lockedWidth = cropLockedWidth, let videoAspect = videoDisplayAspect else { return }
    let viewSize = estimatedVideoViewSize
    guard viewSize.width > 1, viewSize.height > 1 else { return }
    if fittedVideoSize(in: viewSize, aspect: videoAspect).width * cropZoomFactor >= lockedWidth - 0.5 {
      log("Window shows the whole picture again, removing the crop")
      clearCroppingVideo()
    }
  }

  /// Alignment and pan values placing the picture at the given offset from the start of the window,
  /// where the free space is the part of the window the picture does not cover. mpv maps -1 to the
  /// start of the window, 0 to the center and 1 to the end of it, so the offset maps linearly onto
  /// that range. A negative free space means the picture is larger than the window and part of it
  /// is hidden on the opposite side. The alignment is limited to the window, so an offset going
  /// beyond it is moved out of the window with a pan, measured relative to the picture size.
  private func alignmentAndPan(offset: CGFloat, freeSpace: CGFloat, pictureSize: CGFloat)
      -> (align: CGFloat, pan: CGFloat) {
    guard pictureSize > 0.5 else { return (0, 0) }
    let inside = min(max(offset, min(0, freeSpace)), max(0, freeSpace))
    let align = abs(freeSpace) > 0.5 ? min(max(2 * inside / freeSpace - 1, -1), 1) : 0
    return (align, (offset - inside) / pictureSize)
  }

  /// Uses the rectangle mpv reports for the displayed picture to pin it at the size and position it
  /// has at this moment. mpv can display the picture larger than the size that fits the video area
  /// when it is zoomed or panned, and the reported rectangle covers that, so the picture does not
  /// jump when the crop starts. Falls back to the fitted size when the rectangle is not available.
  private func pinPictureAtDisplayedRect(in viewSize: NSSize, fit: NSSize) {
    let osdWidth = player.mpv.getInt(MPVProperty.osdDimensionsW)
    let osdHeight = player.mpv.getInt(MPVProperty.osdDimensionsH)
    guard osdWidth > 0, osdHeight > 0, fit.width > 1 else { return }
    let scaleX = viewSize.width / CGFloat(osdWidth)
    let scaleY = viewSize.height / CGFloat(osdHeight)
    let pictureWidth = CGFloat(osdWidth - player.mpv.getInt(MPVProperty.osdDimensionsMl)
                               - player.mpv.getInt(MPVProperty.osdDimensionsMr)) * scaleX
    guard pictureWidth > 1 else { return }
    cropLockedWidth = pictureWidth
    cropZoomFactor = pictureWidth / fit.width
    cropOffsetLeft = CGFloat(player.mpv.getInt(MPVProperty.osdDimensionsMl)) * scaleX
    cropOffsetBottom = CGFloat(player.mpv.getInt(MPVProperty.osdDimensionsMb)) * scaleY
  }

  /// Aspect ratio of the video as it is displayed, accounting for rotation.
  private var videoDisplayAspect: CGFloat? {
    let (width, height) = player.videoSizeForDisplay
    guard width > 0, height > 0 else { return nil }
    return CGFloat(width) / CGFloat(height)
  }

  /// Largest size with the given aspect ratio that fits in the given size.
  private func fittedVideoSize(in size: NSSize, aspect: CGFloat) -> NSSize {
    guard aspect > 0, aspect.isFinite else { return .zero }
    let width = min(size.width, size.height * aspect)
    return NSSize(width: width, height: width / aspect)
  }

  /// Size of the area the video is drawn into, derived from the window frame. The video container
  /// is laid out with the new size only after the resize, so its current size cannot be used.
  private var estimatedVideoViewSize: NSSize {
    guard let window else { return .zero }
    return NSSize(width: window.frame.width - cropViewInset.width,
                  height: window.frame.height - cropViewInset.height)
  }

  private func unlockAspectRatioForCropping() {
    guard let window, window.aspectRatio != .zero else { return }
    log("Unlocking window aspect ratio for cropping")
    cropUnlockedAspectRatio = true
    window.aspectRatio = .zero
    // A zero ratio has to be paired with unit resize increments: AppKit traps in
    // `-[NSWindow _adjustNeedsDisplayRegionForNewFrame:]` on the next border drag otherwise.
    window.resizeIncrements = NSSize(width: 1, height: 1)
  }

  private func restoreAspectRatioAfterCropping() {
    guard cropUnlockedAspectRatio, !isCroppingVideo else { return }
    cropUnlockedAspectRatio = false
    guard let videoAspect = videoDisplayAspect else { return }
    setWindowAspectRatio(NSSize(width: videoAspect * 1000, height: 1000))
  }

  /// Calculate the window frame from a parsed struct of mpv's `geometry` option.
  func windowFrameFromGeometry(newSize: NSSize? = nil, screen: NSScreen? = nil) -> NSRect? {
    guard let geometry = cachedGeometry ?? player.getGeometry(),
      let screenFrame = (screen ?? window?.screen)?.visibleFrame else { return nil }

    cachedGeometry = geometry
    var winFrame = window!.frame
    if let ns = newSize {
      winFrame.size.width = ns.width
      winFrame.size.height = ns.height
    }
    let winAspect = winFrame.size.aspect
    var widthOrHeightIsSet = false
    // w and h can't take effect at same time
    if let strw = geometry.w, strw != "0" {
      var w: CGFloat
      if strw.hasSuffix("%") {
        w = CGFloat(Double(String(strw.dropLast()))! * 0.01 * Double(screenFrame.width))
      } else {
        w = CGFloat(Int(strw)!)
      }
      w = max(AppData.mainWindowMinSize.width, w)
      winFrame.size.width = w
      winFrame.size.height = w / winAspect
      widthOrHeightIsSet = true
    } else if let strh = geometry.h, strh != "0" {
      var h: CGFloat
      if strh.hasSuffix("%") {
        h = CGFloat(Double(String(strh.dropLast()))! * 0.01 * Double(screenFrame.height))
      } else {
        h = CGFloat(Int(strh)!)
      }
      h = max(AppData.mainWindowMinSize.height, h)
      winFrame.size.height = h
      winFrame.size.width = h * winAspect
      widthOrHeightIsSet = true
    }
    // x, origin is window center
    if let strx = geometry.x, let xSign = geometry.xSign {
      let x: CGFloat
      if strx.hasSuffix("%") {
        x = CGFloat(Double(String(strx.dropLast()))! * 0.01 * Double(screenFrame.width)) - winFrame.width / 2
      } else {
        x = CGFloat(Int(strx)!)
      }
      winFrame.origin.x = xSign == "+" ? x : screenFrame.width - x
      // if xSign equals "-", need set right border as origin
      if (xSign == "-") {
        winFrame.origin.x -= winFrame.width
      }
    }
    // y
    if let stry = geometry.y, let ySign = geometry.ySign {
      let y: CGFloat
      if stry.hasSuffix("%") {
        y = CGFloat(Double(String(stry.dropLast()))! * 0.01 * Double(screenFrame.height)) - winFrame.height / 2
      } else {
        y = CGFloat(Int(stry)!)
      }
      winFrame.origin.y = ySign == "+" ? y : screenFrame.height - y
      if (ySign == "-") {
        winFrame.origin.y -= winFrame.height
      }
    }
    // if x and y are not specified
    if geometry.x == nil && geometry.y == nil && widthOrHeightIsSet {
      winFrame.origin.x = (screenFrame.width - winFrame.width) / 2
      winFrame.origin.y = (screenFrame.height - winFrame.height) / 2
    }
    // if the screen has offset
    winFrame.origin.x += screenFrame.origin.x
    winFrame.origin.y += screenFrame.origin.y

    return winFrame
  }

  /// Determine the screen to use for the window.
  /// - Parameter window: Window to determine the screen for.
  /// - Returns: Screen to use for the given window.
  private func determineScreenToUse(_ window: NSWindow) -> NSScreen {
    // If the window is currently showing on a screen, use this screen
    if window.isOnActiveSpace, let currentScreen = window.screen {
      NSScreen.log("Window is currently showing on screen", currentScreen, subsystem: subsystem)
      return currentScreen
    }
    guard let rectString = UserDefaults.standard.value(forKey: "MainWindowLastPosition") as? String else {
      let selected = window.selectDefaultScreen()
      NSScreen.log("MainWindowLastPosition not found, using default screen", selected,
                   subsystem: subsystem)
      return selected
    }
    let rect = NSRectFromString(rectString)
    guard let lastScreen = NSScreen.screens.first(where: { NSPointInRect(rect.origin, $0.frame) }) else {
      // The previous window origin is not on any screen. Could be an external screen is no longer
      // connected or the arrangement of the screens has changed.
      let selected = window.selectDefaultScreen()
      NSScreen.log("MainWindowLastPosition \(rect.origin) is not within any screens, using default screen",
                   selected, subsystem: subsystem)
      return selected
    }
    // Found a screen containing the previous window origin. Use that screen for the window.
    NSScreen.log("MainWindowLastPosition \(rect.origin) matched", lastScreen, subsystem: subsystem)
    return lastScreen
  }

  override func handleVideoSizeChange() {
    handleVideoSizeChange(keepWindowSize: false)
  }

  /** Set window size when info available, or video size changed. */
  func handleVideoSizeChange(keepWindowSize: Bool) {
    guard loaded, let window else { return }

    // The watch later file is applied while the file loads, so any transform a previous crop left
    // behind is already in effect here. Drop it before the window is sized for the new video.
    resetCropForNewFile()

    // When starting to play the file try and find the screen the window was previously on.
    let screen = player.info.justStartedFile ? determineScreenToUse(window) : window.selectDefaultScreen()
    let screenRect = screen.visibleFrame
    let screenSize = screenRect.size

    let (width, height) = player.videoSizeForDisplay

    // set aspect ratio
    let originalVideoSize = NSSize(width: width, height: height)
    setWindowAspectRatio(originalVideoSize)
    pip.aspectRatio = originalVideoSize

    // mpv can report the same video with a slightly different size more than once while a file is
    // being opened (e.g. 1280x720 followed by 1280x719). Such a report is not a real size change,
    // so the window must not be resized again: doing so would apply the "Resize the window to fit
    // video size" setting a second time and expand the window to the edge of the screen.
    if let lastSizedVideoSize, player.info.currentURL == lastSizedFileURL,
       abs(originalVideoSize.width - lastSizedVideoSize.width) <= 1,
       abs(originalVideoSize.height - lastSizedVideoSize.height) <= 1 {
      log("Ignored insignificant video size change: \(originalVideoSize) (last size: \(lastSizedVideoSize))")
      return
    }

    // A new video or a change of the video resolution invalidates the crop.
    clearCroppingVideo()

    var rect: NSRect
    // Frames derived from the video size have to be widened by the width a docked sidebar
    // reserves, otherwise the video only gets the remaining width of the window.
    var sizedFromVideoSize = false
    let needResizeWindow: Bool

    // Switching between entries of the playlist is not the same as opening a new file: the window
    // must keep its current size instead of having the window sizing rules applied again.
    let isSwitchingPlaylistEntry = player.info.justStartedFile && !player.info.justOpenedFile

    let frame = fsState.priorWindowedFrame ?? window.frame

    if player.info.justStartedFile {
      // Many settings can require the window to be resized/repositioned:
      // - Initial window size
      // - Initial window position
      // - Resize the window to fit video size
      // - Use physical resolution on Retina displays
      // - Direct use of the mpv geometry option
      let resizeTiming = Preference.enum(for: .resizeWindowTiming) as Preference.ResizeWindowTiming
      if isSwitchingPlaylistEntry {
        needResizeWindow = false
      } else {
        switch resizeTiming {
        case .always:
          needResizeWindow = true
        case .onlyWhenOpen:
          needResizeWindow = player.info.justOpenedFile || shouldApplyInitialWindowSize
        case .never:
          needResizeWindow = shouldApplyInitialWindowSize
        }
      }
    } else {
      // video size changed during playback
      needResizeWindow = !keepWindowSize
    }

    if needResizeWindow {
      log("Need to resize window")
      // get videoSize on screen
      var videoSize = originalVideoSize
      if Preference.bool(for: .usePhysicalResolution) {
        videoSize = window.convertFromBacking(
          NSMakeRect(window.frame.origin.x, window.frame.origin.y, CGFloat(width), CGFloat(height))).size
        if videoSize != originalVideoSize {
          log("""
            Adjusted size from \(originalVideoSize) to \(videoSize) based on physical \
            resolution of display
            """)
        }
      }
      let resizePreference = Preference.enum(for: .resizeWindowOption) as Preference.ResizeWindowOption
      if player.info.justStartedFile {
        let sizeBefore = videoSize
        if resizePreference == .fitScreen {
          videoSize = videoSize.shrink(toSize: screenSize)
          if sizeBefore != videoSize {
            log("Resized window to \(videoSize) to fit in screen")
          }
        } else {
          let resizeRatio = resizePreference.ratio
          videoSize = videoSize.multiply(CGFloat(resizeRatio))
          if sizeBefore != videoSize {
            log("Resized window to \(resizeRatio)x video size \(videoSize)")
          }
        }
      }
      // check screen size
      videoSize = videoSize.satisfyMaxSizeWithSameAspectRatio(screenSize)
      // guard min size
      // must be slightly larger than the min size, or it will crash when the min size is auto saved as window frame size.
      videoSize = videoSize.satisfyMinSizeWithSameAspectRatio(AppData.mainWindowMinSize)
      // The configured initial window size/position (mpv's geometry option) takes precedence over
      // the "Resize the window to fit video size" setting. mpv can report the video size more than
      // once while a file is opened, so the geometry must be applied for every report during the
      // open. Otherwise the first report would size the window from the geometry option and a later
      // report would resize it to the size given by the "Resize the window to fit video size"
      // setting, making the window expand to fill the screen.
      if (shouldApplyInitialWindowSize || player.info.justStartedFile),
         let wfg = windowFrameFromGeometry(newSize: videoSize, screen: screen) {
        rect = wfg
        sizedFromVideoSize = true
        log("Adjusted window frame based on geometry option: \(rect)")
      } else if shouldApplyInitialWindowSize {
        rect = videoSize.centeredRect(in: screenRect)
        sizedFromVideoSize = true
        log("Centered window in screen: \(rect)")
      } else if player.info.justStartedFile, resizePreference == .fitScreen {
        rect = screenRect.centeredResize(to: videoSize)
        sizedFromVideoSize = true
        log("Centered window in screen and resized: \(rect)")
      } else {
        rect = frame.centeredResize(to: videoSize)
        sizedFromVideoSize = true
        log("Resized window preserving centering: \(rect)")
      }
    } else if shouldApplyInitialWindowSize {
      rect = originalVideoSize.centeredRect(in: screenRect)
      sizedFromVideoSize = true
      log("Centered original sized window in screen: \(rect)")
    } else if isSwitchingPlaylistEntry {
      // Switching entries in the playlist must not change the window size.
      rect = frame
      log("Kept window frame when switching playlist entry: \(rect)")
    } else {
      // user is navigating in playlist. remain same window area.
      rect = frame.areaPreservingResized(newWidth: CGFloat(width), height: CGFloat(height))
      log("Adjusted height of window preserving area: \(rect)")
    }

    shouldApplyInitialWindowSize = false
    lastSizedFileURL = player.info.currentURL
    lastSizedVideoSize = originalVideoSize

    if sizedFromVideoSize {
      rect = frameIncludingDockedSidebars(rect)
    }

    let rectBefore = rect
    rect = rect.constrain(in: screenRect)
    if rectBefore != rect {
      log("Constrained window frame to be in screen: \(rect)")
    }

    if player.info.justOpenedFile && !Preference.bool(for: .edgeToEdgeVideo) && Preference.bool(for: .dockedControlBarAndTitlebar) {
      rect.size.height += titleBarView.frame.height
      if oscPosition == .bottom {
        rect.size.height += oscBottomView.frame.height
      }
    }

    if sizedFromVideoSize, dockedSidebarInset > 0, !Preference.unlockWindowAspectRatio,
       rect.height > 0, rect.width.isFinite {
      // The frame is wider than the video by the width of the docked sidebar, so the window aspect
      // ratio has to be locked for the new height. A ratio locked at the previous height would make
      // the first border drag snap the window back to its old size.
      window.aspectRatio = windowAspectRatio(includingSidebarsFor: originalVideoSize,
                                             height: rect.height)
    }

    if Preference.unlockWindowAspectRatio && !player.info.justOpenedFile {
      // do nothing when window aspect ratio is unlocked
      // however, if this is the first time opening the window, still apply the sizing logic
    } else if fsState.isFullscreen {
      log("In full screen mode, setting prior window frame")
      fsState.priorWindowedFrame = rect
    } else {
      log("Setting window frame to: \(rect)")
      let isValidFrame = rect.origin.x.isFinite && rect.origin.y.isFinite
        && rect.width.isFinite && rect.height.isFinite
        && rect.width >= AppData.mainWindowMinSize.width
        && rect.height >= AppData.mainWindowMinSize.height
      if !isValidFrame {
        // Handing AppKit an invalid (NaN/zero sized) frame makes it trap while animating the
        // window, so keep the current frame instead.
        log("Ignoring invalid window frame: \(rect)")
      } else if rect == window.frame {
        // Nothing to do, and re-applying the frame would interrupt the animation AppKit just
        // started for `animate: true`.
        log("Window frame already up to date, skipping setFrame")
      } else if player.disableWindowAnimation || Preference.bool(for: .disableAnimations) || !window.isVisible {
        window.setFrame(rect, display: true, animate: false)
      } else {
        // animated `setFrame` can be inaccurate!
        window.setFrame(rect, display: true, animate: true)
        window.setFrame(rect, display: true)
      }
      updateWindowParametersForMPV(withFrame: rect)
    }

    // generate thumbnails after video loaded if it's the first time
    if !isVideoLoaded {
      player.generateThumbnails()
      isVideoLoaded = true
    }

    // UI and slider
    updatePlayTime(withDuration: true, andProgressBar: true)
    player.events.emit(.windowSizeAdjusted, data: rect)
  }

  func updateWindowParametersForMPV(withFrame frame: NSRect? = nil) {
    guard let window else { return }
    if let videoWidth = player.info.videoWidth {
      // A docked sidebar is part of the window but not of the video area so it must not count
      // towards the scale the video is displayed at.
      let videoAreaWidth = (frame ?? window.frame).width - dockedSidebarInset
      let windowScale = Double(videoAreaWidth) / Double(videoWidth)
      player.info.cachedWindowScale = windowScale
      player.mpv.setDouble(MPVOption.Window.windowScale, windowScale, level: .verbose)
    }
  }

  func setWindowScale(_ scale: Double) {
    guard loaded, let window, fsState == .windowed else { return }
    let screenFrame = (window.screen ?? NSScreen.main!).visibleFrame
    let (videoWidth, videoHeight) = player.videoSizeForDisplay
    let newFrame: NSRect
    // calculate 1x size
    let useRetinaSize = Preference.bool(for: .usePhysicalResolution)
    let logicalFrame = NSRect(x: window.frame.origin.x,
                             y: window.frame.origin.y,
                             width: CGFloat(videoWidth),
                             height: CGFloat(videoHeight))
    var finalSize = (useRetinaSize ? window.convertFromBacking(logicalFrame) : logicalFrame).size
    // calculate scaled size
    let scalef = CGFloat(scale)
    finalSize.width *= scalef
    finalSize.height *= scalef
    // A docked sidebar is not part of the video area, so it has to be added on top of the size
    // the video is displayed at.
    finalSize.width += dockedSidebarInset
    // set size
    if finalSize.width > screenFrame.size.width || finalSize.height > screenFrame.size.height {
      // if final size is bigger than screen
      newFrame = window.frame.centeredResize(to: window.frame.size.shrink(toSize: screenFrame.size)).constrain(in: screenFrame)
    } else {
      // otherwise, resize the window normally
      newFrame = window.frame.centeredResize(to: finalSize.satisfyMinSizeWithSameAspectRatio(AppData.mainWindowMinSize)).constrain(in: screenFrame)
    }
    window.setFrame(newFrame, display: true, animate: true)
    MemoryUsage.shared.logUsage("after window scale changed (\(newFrame.width)x\(newFrame.height))")
  }

  // MARK: - UI: Others

  private func blackOutOtherMonitors() {
    screens = NSScreen.screens.filter { $0 != window?.screen }

    for window in blackWindows {
      window.orderOut(self)
    }
    blackWindows = []

    for screen in screens {
      var screenRect = screen.frame
      screenRect.origin = CGPoint(x: 0, y: 0)
      let blackWindow = NSWindow(contentRect: screenRect, styleMask: [], backing: .buffered, defer: false, screen: screen)
      blackWindow.backgroundColor = .black
      blackWindow.level = .iinaBlackScreen

      blackWindows.append(blackWindow)
      blackWindow.orderFront(self)
    }
  }

  private func removeBlackWindow() {
    for window in blackWindows {
      window.orderOut(self)
    }
    blackWindows = []
  }

  override func setWindowFloatingOnTop(_ onTop: Bool, updateOnTopStatus: Bool = true) {
    guard !fsState.isFullscreen else { return }
    super.setWindowFloatingOnTop(onTop, updateOnTopStatus: updateOnTopStatus)

    resetCollectionBehavior()
    // don't know why they will be disabled
    standardWindowButtons.forEach { $0.isEnabled = true }
  }

  func showSubChooseMenu(forView view: NSView, showLoadedSubs: Bool = false) {
    let activeSubs = player.info.trackList(.sub) + player.info.trackList(.secondSub)
    let menu = NSMenu()
    menu.autoenablesItems = false
    // loaded subtitles
    if showLoadedSubs {
      if player.info.subTracks.isEmpty {
        menu.addItem(withTitle: NSLocalizedString("subtrack.no_loaded", comment: "No subtitles loaded"), enabled: false)
      } else {
        menu.addItem(withTitle: NSLocalizedString("track.none", comment: "<None>"),
                     action: #selector(self.chosenSubFromMenu(_:)), target: self,
                     stateOn: player.info.sid == 0 ? true : false)

        for sub in player.info.subTracks {
          menu.addItem(withTitle: sub.readableTitle,
                       action: #selector(self.chosenSubFromMenu(_:)),
                       target: self,
                       obj: sub,
                       stateOn: sub.id == player.info.sid ? true : false)
        }
      }
      menu.addItem(NSMenuItem.separator())
    }
    // external subtitles
    let addMenuItem = { (sub: FileInfo) -> Void in
      let isActive = !showLoadedSubs && activeSubs.contains { $0.externalFilename == sub.path }
      menu.addItem(withTitle: "\(sub.filename).\(sub.ext)",
                   action: #selector(self.chosenSubFromMenu(_:)),
                   target: self,
                   obj: sub,
                   stateOn: isActive ? true : false)

    }
    if player.info.currentSubsInfo.isEmpty {
      menu.addItem(withTitle: NSLocalizedString("subtrack.no_external", comment: "No external subtitles found"),
                   enabled: false)
    } else {
      if let videoInfo = player.info.currentVideosInfo.first(where: { $0.url == player.info.currentURL }),
        !videoInfo.relatedSubs.isEmpty {
        videoInfo.relatedSubs.forEach(addMenuItem)
        menu.addItem(NSMenuItem.separator())
      }
      player.info.currentSubsInfo.sorted { (f1, f2) in
        return f1.filename.localizedStandardCompare(f2.filename) == .orderedAscending
      }.forEach(addMenuItem)
    }
    NSMenu.popUpContextMenu(menu, with: NSApp.currentEvent!, for: view)
  }

  @objc func chosenSubFromMenu(_ sender: NSMenuItem) {
    if let fileInfo = sender.representedObject as? FileInfo {
      player.loadExternalSubFile(fileInfo.url)
    } else if let sub = sender.representedObject as? MPVTrack {
      player.setTrack(sub.id, forType: .sub)
    } else {
      player.setTrack(0, forType: .sub)
    }
  }

  @objc func menuToggleLiveText(_ item: NSMenuItem) {
    Preference.set(!Preference.bool(for: .enableLiveText), for: .enableLiveText)
  }

  // MARK: - Sync UI with playback

  func isUITimerNeeded() -> Bool {
    let isShowingFadeableViews = animationState == .shown || animationState == .willShow
    let isShowingOSD = osdAnimationState == .shown || osdAnimationState == .willShow
    return isShowingFadeableViews || isShowingOSD
  }

  override func updatePlayTime(withDuration duration: Bool, andProgressBar: Bool) {
    super.updatePlayTime(withDuration: duration, andProgressBar: andProgressBar)
    syncPIPPlaybackState()

    if osdAnimationState == .shown, let osdLastMessage = self.osdLastMessage {
      let message: OSDMessage
      switch osdLastMessage {
      case .pause, .resume, .showTime(_):
        message = osdLastMessage
      case .seek(_, _, _):
        let current = player.info.videoPosition?.stringRepresentation ?? Constants.String.videoTimePlaceholder
        let total = player.info.videoDuration?.stringRepresentation ?? Constants.String.videoTimePlaceholder
        let percentage = (player.info.videoPosition / player.info.videoDuration) ?? 1
        message = .seek(current, total, percentage)
      default:
        return
      }

      self.osdLastMessage = message
      osdView.updateViews(fromMessage: message, player: player)
    }
  }

  override func updatePlayButtonState(paused: Bool) {
    super.updatePlayButtonState(paused: paused)
    if paused {
      speedValueIndex = AppData.availableSpeedValues.count / 2
    }
    syncPIPPlaybackState()
  }

  /// Configure the OSC arrow buttons based on IINA's `Use left/right button for` setting.
  ///
  /// For most settings the button is configured to be a
  /// [momentaryPushIn](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/momentarypushin)
  /// button. However if the button is set to control playback speed the button is configured to be a
  /// [multiLevelAccelerator](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/multilevelaccelerator)
  /// button. This allows the user to control the speed using pressure when using devices that support pressure sensitivity.
  func updateArrowButtons() {
    if arrowBtnFunction == .playlist {
      leftArrowButton.image = #imageLiteral(resourceName: "nextl")
      rightArrowButton.image = #imageLiteral(resourceName: "nextr")
    } else {
      leftArrowButton.image = #imageLiteral(resourceName: "speedl")
      rightArrowButton.image = #imageLiteral(resourceName: "speed")
    }
    if arrowBtnFunction == .speed {
      leftArrowButton.setButtonType(.multiLevelAccelerator)
      rightArrowButton.setButtonType(.multiLevelAccelerator)
    } else {
      leftArrowButton.setButtonType(.momentaryPushIn)
      rightArrowButton.setButtonType(.momentaryPushIn)
    }
  }

  override func updateVolume() {
    guard loaded else { return }
    super.updateVolume()
  }

  // MARK: - IBActions

  @IBAction override func playButtonAction(_ sender: NSButton) {
    super.playButtonAction(sender)
    if player.info.state == .paused {
      // speed is already reset by playerCore
      speedValueIndex = AppData.availableSpeedValues.count / 2
      // set speed to 0 if is fastforwarding
      if isFastforwarding {
        player.setSpeed(1)
        isFastforwarding = false
      }
    }
  }

  @IBAction override func muteButtonAction(_ sender: NSButton) {
    super.muteButtonAction(sender)
    player.sendOSD(player.info.isMuted ? .mute : .unMute)
  }

  /// User has triggered the left button in the OSC.
  ///
  /// The behavior of the button depends upon the `Use left/right button for` setting found in the
  /// `On Screen Controller` section on the `UI` tab of IINA's settings. For most settings the button is configured to be a
  /// [momentaryPushIn](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/momentarypushin)
  /// button. However if the button is set to control playback speed the button is configured to be a
  /// [multiLevelAccelerator](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/multilevelaccelerator)
  /// button. This allows the user to control the speed using pressure when using devices that support pressure sensitivity.
  /// - Parameter sender: The button invoking this action.
  @IBAction func leftButtonAction(_ sender: NSButton) {
    switch arrowBtnFunction {
    case .playlist, .seek:
      arrowButtonAction(left: true)
    case .speed:
      let speeds = AppData.availableSpeedValues.count
      // If fast forwarding change speed to 1x
      if speedValueIndex > speeds / 2 {
        speedValueIndex = speeds / 2
      }

      if sender.intValue == 0 { // Released
        if maxPressure == 1 &&
          (speedValueIndex < speeds / 2 - 1 ||
          Date().timeIntervalSince(lastClick) < minimumPressDuration) { // Single click ended, 2x speed
          speedValueIndex = oldIndex - 1
        } else { // Force Touch or long press ended
          speedValueIndex = speeds / 2
        }
        maxPressure = 0
      } else {
        if sender.intValue == 1 && maxPressure == 0 { // First press
          oldIndex = speedValueIndex
          speedValueIndex -= 1
          lastClick = Date()
        } else { // Force Touch
          speedValueIndex = max(oldIndex - Int(sender.intValue), 0)
        }
        maxPressure = max(maxPressure, sender.intValue)
      }
      arrowButtonAction(left: true)
    }
  }

  /// User has triggered the right button in the OSC.
  ///
  /// The behavior of the button depends upon the `Use left/right button for` setting found in the
  /// `On Screen Controller` section on the `UI` tab of IINA's settings. For most settings the button is configured to be a
  /// [momentaryPushIn](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/momentarypushin)
  /// button. However if the button is set to control playback speed the button is configured to be a
  /// [multiLevelAccelerator](https://developer.apple.com/documentation/appkit/nsbutton/buttontype/multilevelaccelerator)
  /// button. This allows the user to control the speed using pressure when using devices that support pressure sensitivity.
  /// - Parameter sender: The button invoking this action.
  @IBAction func rightButtonAction(_ sender: NSButton) {
    switch arrowBtnFunction {
    case .playlist, .seek:
      arrowButtonAction(left: false)
    case .speed:
      let speeds = AppData.availableSpeedValues.count
      // If rewinding change speed to 1x
      if speedValueIndex < speeds / 2 {
        speedValueIndex = speeds / 2
      }

      if sender.intValue == 0 { // Released
        if maxPressure == 1 &&
          (speedValueIndex > speeds / 2 + 1 ||
          Date().timeIntervalSince(lastClick) < minimumPressDuration) { // Single click ended
          speedValueIndex = oldIndex + 1
        } else { // Force Touch or long press ended
          speedValueIndex = speeds / 2
        }
        maxPressure = 0
      } else {
        if sender.intValue == 1 && maxPressure == 0 { // First press
          oldIndex = speedValueIndex
          speedValueIndex += 1
          lastClick = Date()
        } else { // Force Touch
          speedValueIndex = min(oldIndex + Int(sender.intValue), speeds - 1)
        }
        maxPressure = max(maxPressure, sender.intValue)
      }
      arrowButtonAction(left: false)
    }
  }

  /** handle action of both left and right arrow button */
  func arrowButtonAction(left: Bool) {
    switch arrowBtnFunction {
    case .speed:
      isFastforwarding = true
      let speedValue = AppData.availableSpeedValues[speedValueIndex]
      player.setSpeed(speedValue)
      // if is paused
      if player.info.state == .paused {
        player.resume()
      }

    case .playlist:
      player.navigateInPlaylist(nextMedia: !left)

    case .seek:
      player.seek(relativeSecond: left ? -10 : 10, option: .relative)

    }
  }

  func updateSpeedLabel(speed: Double) {
    if (speed == 1) {
      oscSpeedLabelLeft.isHidden = true
      oscSpeedLabelRight.isHidden = true
    } else if speed < 1 {
      oscSpeedLabelLeft.isHidden = false
      oscSpeedLabelRight.isHidden = true
      oscSpeedLabelLeft.stringValue = String(format: "%.2fx", speed)
    } else if speed > 1 {
      oscSpeedLabelLeft.isHidden = true
      oscSpeedLabelRight.isHidden = false
      let fmt = NumberFormatter()
      fmt.numberStyle = .decimal
      fmt.maximumSignificantDigits = 3
      oscSpeedLabelRight.stringValue = fmt.string(for: speed)! + "x"
    }
  }

  @objc func ontopButtonAction(_ sender: NSButton) {
    setWindowFloatingOnTop(!isOntop)
  }

  /** When slider changes */
  @IBAction override func playSliderChanges(_ sender: NSSlider) {
    // guard let event = NSApp.currentEvent else { return }
    guard player.info.state.active, player.info.state != .loading else { return }
    super.playSliderChanges(sender)

    updateTimePreview(sender.doubleValue / sender.maxValue)
  }

  @objc func toolBarButtonAction(_ sender: NSButton) {
    guard let buttonType = Preference.ToolBarButton(rawValue: sender.tag) else { return }
    switch buttonType {
    case .fullScreen:
      toggleWindowFullScreen()
    case .musicMode:
      player.switchToMiniPlayer()
    case .pip:
      if pipStatus == .inPIP {
        exitPIP()
      } else if pipStatus == .notInPIP {
        enterPIP()
      }
    case .playlist:
      sidebars.show(sidebar: .playlist)
    case .settings:
      sidebars.show(sidebar: .settings)
    case .subTrack:
      showSubChooseMenu(forView: sender, showLoadedSubs: true)
    case .screenshot:
      player.screenshot()
    case .plugins:
      sidebars.show(sidebar: .plugins)
    case .liveText:
      Preference.set(!Preference.bool(for: .enableLiveText), for: .enableLiveText)
    }
  }

  override func handleIINACommand(_ cmd: IINACommand) {
    super.handleIINACommand(cmd)
    switch cmd {
    case .toggleMusicMode:
      player.switchToMiniPlayer()
    case .liveText:
      menuToggleLiveText(.dummy)
    default:
      break
    }
  }

  // MARK: - Time Preveiew & Thumbnail

  /// Gap between the time preview and the progress bar.
  private static let timePreviewGap: CGFloat = 5

  /// Distance between the thumbnail preview and the progress bar. The time preview used to be displayed
  /// above the progress bar, between the progress bar and the thumbnail, so the thumbnail was kept
  /// `timePreviewHeight + 2 * timePreviewGap` (32 points) away from the progress bar. The time preview is
  /// now displayed below the progress bar, so that distance is halved twice to 8 points.
  private static let thumbnailGap: CGFloat = 8

  /// Gap between the thumbnail preview and the time preview when both are displayed below the progress bar.
  private static let thumbnailBelowGap: CGFloat = 2

  /** Display time label when mouse over slider */
  private func updateTimePreviewAndThumbnail(_ posInWindow: NSPoint) {
    guard let duration = player.info.videoDuration else {
      thumbnailPeekView.isHidden = true
      timePreviewView.isHidden = true
      return
    }

    let mouseXPos = playSlider.convert(posInWindow, from: nil).x
    let percentage = Double((mouseXPos - 3) / (playSlider.bounds.width - 6)).clamped(to: (0...1))

    timePreviewView.isHidden = false
    let previewTime = duration * percentage
    updateTimePreview(percentage)
    let sliderFrameInWindow = playSlider.convert(playSlider.bounds, to: nil)

    if player.info.thumbnailsReady, let image = player.info.getThumbnail(forSecond: previewTime.second)?.image {
      thumbnailPeekView.imageView.image = image.rotate(rotation)
      thumbnailPeekView.isHidden = false

      // In some formats (like most of Japanese TV video formats), display aspect ratios (DAR) are different from the
      // sample aspect ratio (SAR). A typical configuration is SAR 1440x1080i (4:3) w/ DAR 1920x1080 (16:9). We use video
      // display size to consider pixel formats as well as rotation from metadata properly display the thumbnail.
      let (videoWidth, videoHeight) = player.videoSizeForDisplay
      let displayAspectRatio = CGFloat(videoWidth) / CGFloat(videoHeight)

      let width = CGFloat(UserDefaults.standard.integer(forKey: "thumbnailWidth"))
      let height = round(width / displayAspectRatio)
      let showAbove = canShowThumbnailAbove(topOfThumbnail: sliderFrameInWindow.maxY + Self.thumbnailGap + height)
      let yPos = if showAbove {
        sliderFrameInWindow.maxY + Self.thumbnailGap
      } else {
        min(sliderFrameInWindow.minY, timePreviewView.frame.minY) - height - Self.thumbnailBelowGap
      }
      thumbnailPeekView.frame.size = NSSize(width: width, height: height)
      thumbnailPeekView.frame.origin = NSPoint(x: round(posInWindow.x - thumbnailPeekView.frame.width / 2), y: yPos)
    } else {
      thumbnailPeekView.isHidden = true
    }
  }

  private func updateTimePreview(_ percentage: Double) {
    guard let duration = player.info.videoDuration else { return }
    let time = duration * percentage
    let chapterTitle = if let chapter = player.info.getChapter(forVideoTime: time) {
      chapter.title + "\n"
    } else {
      ""
    }
    timePreviewView.textField.stringValue = chapterTitle + time.stringRepresentation

    let sliderFrame = playSlider.convert(playSlider.bounds, to: nil)
    let labelHeight = timePreviewView.bounds.height

    // The time preview is displayed below the progress bar. When the control bar is docked at the
    // bottom of the window, the only space below the progress bar is the padding of the control bar,
    // so the label is centered in that space and falls back to the position above the progress bar
    // when it does not fit there (e.g. a chapter title makes the label taller, or the compact UI
    // leaves less padding). Otherwise the whole video area below the progress bar is available.
    let timeLabelYPos: CGFloat
    if oscPosition == .bottom, let barFrame = currentControlBar.map({ $0.convert($0.bounds, to: nil) }) {
      let spaceBelow = sliderFrame.minY - barFrame.minY
      if labelHeight + 2 <= spaceBelow {
        timeLabelYPos = sliderFrame.minY - (spaceBelow + labelHeight) / 2
      } else {
        timeLabelYPos = sliderFrame.maxY + Self.timePreviewGap
      }
    } else {
      let posBelow = sliderFrame.minY - labelHeight - Self.timePreviewGap
      timeLabelYPos = posBelow >= 0 ? posBelow : sliderFrame.maxY + Self.timePreviewGap
    }
    let previewX = sliderFrame.origin.x + sliderFrame.size.width * CGFloat(percentage)
      - timePreviewView.frame.width / 2
    timePreviewView.frame.origin = CGPoint(x: previewX.rounded(), y: timeLabelYPos)
  }


  // MARK: - Utility

  private func resetCollectionBehavior() {
    guard !fsState.isFullscreen else { return }
    if Preference.bool(for: .useLegacyFullScreen) {
      window?.collectionBehavior = [.managed, .fullScreenAuxiliary]
    } else {
      window?.collectionBehavior = [.managed, .fullScreenPrimary]
    }
  }

}

// MARK: - Picture in Picture

extension MainWindowController: PIPViewControllerDelegate {

  func enterPIP() {
    guard pipStatus != .inPIP else { return }
    pipStatus = .inPIP
    liveText.clearAnalysis()
    showUI()

    pipVideo = NSViewController()
    pipVideo.view = videoView
    pip.playing = player.info.state == .playing
    pip.title = window?.title

    pip.presentAsPicture(inPicture: pipVideo)
    pipOverlayView.isHidden = false
    syncPIPPlaybackState()

    if let window = self.window {
      let windowShouldDoNothing = window.styleMask.contains(.fullScreen) || window.isMiniaturized
      let pipBehavior = windowShouldDoNothing ? .doNothing : Preference.enum(for: .windowBehaviorWhenPip) as Preference.WindowBehaviorWhenPip
      switch pipBehavior {
      case .doNothing:
        break
      case .hide:
        isWindowHidden = true
        window.orderOut(self)
        break
      case .minimize:
        isWindowMiniaturizedDueToPip = true
        window.miniaturize(self)
        break
      }
      if Preference.bool(for: .pauseWhenPip) {
        player.pause()
      }
    }

    player.events.emit(.pipChanged, data: true)
    NotificationCenter.default.post(name: .iinaPIPStatusChanged, object: self, userInfo: ["enable": true])
  }

  func exitPIP() {
    guard pipStatus == .inPIP else { return }
    prepareForPIPClosure(pip)
    // Prod Swift to pick the dismiss(_ viewController: NSViewController)
    // overload over dismiss(_ sender: Any?). A change in the way implicitly
    // unwrapped optionals are handled in Swift means that the wrong method
    // is chosen in this case. See https://bugs.swift.org/browse/SR-8956.
    pip.dismiss(pipVideo!)
  }

  func doneExitingPIP() {
    if isWindowHidden {
      window?.makeKeyAndOrderFront(self)
    }

    pipStatus = .notInPIP

    addVideoViewToWindow()
    oscFloatingView.updatePosition()

    // Similarly, we need to run a redraw here as well. We check to make sure we are paused, because
    // this causes a janky animation in either case but as it's not necessary while the video is
    // playing and significantly more noticeable, we only redraw if we are paused. The forceDraw
    // method checks to make sure drawing is required.
    forceDraw("exiting PiP")

    updateTimer()

    isWindowMiniaturizedDueToPip = false
    isWindowHidden = false
    liveText.requestAnalysis()
    player.events.emit(.pipChanged, data: false)
    NotificationCenter.default.post(name: .iinaPIPStatusChanged, object: self, userInfo: ["enable": false])
  }

  func prepareForPIPClosure(_ pip: PIPViewController) {
    guard pipStatus == .inPIP else { return }
    guard let window else { return }
    // This is called right before we're about to close the PIP
    pipStatus = .intermediate

    // Hide the overlay view preemptively, to prevent any issues where it does
    // not hide in time and ends up covering the video view (which will be added
    // to the window under everything else, including the overlay).
    pipOverlayView.isHidden = true

    // Set frame to animate back to
    let newVideoSize = videoView.frame.size.shrink(toSize: window.frame.size)
    pip.replacementRect = newVideoSize.centeredRect(in: .init(origin: .zero, size: window.frame.size))
    pip.replacementWindow = window

    // Bring the window to the front and deminiaturize it
    NSApp.activate(ignoringOtherApps: true)
    window.deminiaturize(pip)
  }

  func pipWillClose(_ pip: PIPViewController) {
    prepareForPIPClosure(pip)
  }

  func pipDidClose(_ pip: PIPViewController) {
    doneExitingPIP()
  }

  func pipActionPlay(_ pip: PIPViewController) {
    player.resume()
  }

  func pipActionPause(_ pip: PIPViewController) {
    player.pause()
  }

  func pipActionStop(_ pip: PIPViewController) {
    // Stopping PIP pauses playback
    player.pause()
  }

  func pipAction(_ pip: PIPViewController, skipInterval interval: TimeInterval) {
    player.seek(relativeSecond: interval, option: .relative)
  }

  func syncPIPPlaybackState() {
    guard pipStatus == .inPIP,
          pip.responds(to: NSSelectorFromString("updatePlaybackStateUsingBlock:")) else { return }
    let playing = player.info.state == .playing
    let elapsed = player.info.videoPosition?.second ?? 0
    let duration = player.info.videoDuration?.second ?? 0
    pip.updatePlaybackState { state in
      state.contentType = 1
      state.contentDuration = duration
      state.setPlaybackRate(playing ? player.info.playSpeed : 0, elapsedTime: elapsed, timeControlStatus: playing ? 2 : 0)
    }
  }
}