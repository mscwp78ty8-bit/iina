//
//  SidebarPlaylistPane.swift
//  iina
//
//  Created by Hechen Li on 2026-06-19.
//  Copyright © 2026 lhc. All rights reserved.
//

fileprivate let PrefixMinLength = 7
fileprivate let FilenameMinLength = 12

fileprivate let MenuItemTagCut = 601
fileprivate let MenuItemTagCopy = 602
fileprivate let MenuItemTagPaste = 603
fileprivate let MenuItemTagDelete = 604


fileprivate let ui = UIHelper.shared

/// Gaps around the thumbnail. The leading and trailing values are chosen so that the distance from
/// the thumbnail to the list's leading edge matches the distance to the file name on its trailing
/// side.
fileprivate let ThumbnailLeadingPadding: CGFloat = 3
fileprivate let ThumbnailTrailingPadding: CGFloat = 5

fileprivate extension LayoutValue {
  static let toolbarPaddingVertical = LayoutValue(5, 3)
  static let toolbarPaddingHorizontal = LayoutValue(12, 10)
  static let tableRowHeight = LayoutValue(80, 69)
  static let thumbnailWidth = LayoutValue(135, 116)
  static let thumbnailHeight = LayoutValue(76, 65)
}


class SidebarPlaylistPane: NSView, SidebarPane {
  let prefObserver = Preference.Observer()
  weak var player: PlayerCore!

  private var scrollView: NSScrollView!
  var tableView: NSTableView!
  private var addBtn: NSButton!
  private var removeBtn: NSButton!
  private var deleteBtn: NSButton!
  private var loopBtn: NSButton!
  private var shuffleBtn: NSButton!
  private var sortBtn: NSButton!
  private var totalLengthLabel: NSTextField!
  private var addFileMenu: NSMenu!

  var horizontalScroll: ((Bool) -> Void)?

  @Atomic private var playlistTotalLengthIsReady = false
  @Atomic private var playlistTotalLength: Double? = nil

  var selectedRows: IndexSet?

  /// A request to scroll the playing entry into view that could not be carried out yet, because the
  /// pane had no size at the time (the playlist sidebar is closed) or because the table had not laid
  /// out the rows produced by the last reload. It is retried from `layout()`, from
  /// `performScrollToPlayingEntry(force:)` and when the sidebar finishes showing, and only cleared
  /// once the scroll has actually been performed.
  private var pendingScrollToPlayingEntry = false
  /// Whether the pending request must center the playing entry even if it is already visible.
  private var pendingScrollToPlayingEntryIsForced = false
  /// Observer of `.iinaSidebarStatusChanged`, used to retry a pending scroll once the playlist
  /// sidebar has finished sliding in.
  private var sidebarStatusObserver: NSObjectProtocol?

  init(player: PlayerCore) {
    self.player = player
    super.init(frame: .zero)

    self.addFileMenu = NSMenu()
    addFileMenu.addItem(
      withTitle: NSLocalizedString("sidebar.add_file", comment: ""), action: #selector(addFileAction), target: self)
    addFileMenu.addItem(
      withTitle: NSLocalizedString("sidebar.add_url", comment: ""), action: #selector(addURLAction), target: self)

    func makeButton(_ title: String, _ imageName: String, _ action: Selector) -> NSButton {
      let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
      let btn = NSButton(image: .sf(imageName, withConfiguration: config)!, target: self, action: action)
      btn.isBordered = false
      btn.toolTip = NSLocalizedString("mini_player.\(title)", comment: title)
      btn.imageScaling = .scaleNone
      return btn
    }

    loopBtn = makeButton("loop", "repeat", #selector(loopBtnAction))
    loopBtn.bezelStyle = .smallSquare
    loopBtn.setButtonType(.momentaryPushIn)
    updateLoopBtnStatus()
    shuffleBtn = makeButton("shuffle", "shuffle", #selector(shuffleBtnAction))
    updateShuffleBtnStatus()
    sortBtn = makeButton("sort", "arrow.up.arrow.down", #selector(sortBtnAction))
    addBtn = makeButton("add", "plus", #selector(addToPlaylistBtnAction))
    removeBtn = makeButton("remove", "minus", #selector(removeBtnAction))
    deleteBtn = makeButton("delete", "trash", #selector(clearPlaylistBtnAction))

    totalLengthLabel = NSTextField(labelWithString: "")
    totalLengthLabel.textColor = .secondaryLabelColor
    totalLengthLabel.font = .controlContentFont(ofSize: 11)
    totalLengthLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    hideTotalLength()

    self.scrollView = NSScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false

    self.tableView = NSTableView()
    tableView.style = .plain
    tableView.intercellSpacing = .init(width: 0, height: 2)
    tableView.allowsColumnResizing = false
    tableView.allowsEmptySelection = true
    tableView.allowsMultipleSelection = true
    tableView.delegate = self
    tableView.dataSource = self
    tableView.menu = NSMenu()
    tableView.menu!.delegate = self
    tableView.target = self
    tableView.doubleAction = #selector(doubleAction)
    tableView.registerForDraggedTypes([.iinaPlaylistItem, .nsFilenames, .nsURL, .string])
    tableView.headerView = nil
    tableView.backgroundColor = .sidebarTableBackground
    tableView.gridStyleMask = [.solidHorizontalGridLineMask]

    tableView.rowHeight = LayoutValue.tableRowHeight.get()
    LayoutValue.tableRowHeight.use { [weak self] val in
      self?.tableView.rowHeight = val
      self?.tableView.reloadData()
    }

    let thumbnailColumn = NSTableColumn(identifier: .thumbnail)
    func thumbnailColumnWidth(_ thumbnailWidth: CGFloat) -> CGFloat {
      thumbnailWidth + ThumbnailLeadingPadding + ThumbnailTrailingPadding
    }
    thumbnailColumn.width = thumbnailColumnWidth(LayoutValue.thumbnailWidth.get())
    LayoutValue.thumbnailWidth.use { [weak self, weak thumbnailColumn] val in
      thumbnailColumn?.width = thumbnailColumnWidth(val)
      self?.tableView.reloadData()
    }
    tableView.addTableColumn(thumbnailColumn)

    tableView.addTableColumn(NSTableColumn(identifier: .trackName))
    // Let the file name column take all the remaining width, so its text ends close to the
    // list's trailing edge.
    tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

    scrollView.documentView = tableView

    let buttonContainer = NSView()
    buttonContainer.translatesAutoresizingMaskIntoConstraints = false

    let buttonStack = ui.hStack(spacing: 8)
    buttonStack.distribution = .gravityAreas
    // Dim the playlist toolbar controls to 60% opacity.
    buttonStack.alphaValue = 0.6

    [loopBtn, shuffleBtn, sortBtn].forEach {
      buttonStack.addView($0, in: .leading)
    }
    buttonStack.addView(totalLengthLabel, in: .center)
    [addBtn, removeBtn, deleteBtn].forEach {
      buttonStack.addView($0, in: .trailing)
    }
    buttonContainer.addSubview(buttonStack)
    buttonStack.padding(.horizontal(.toolbarPaddingHorizontal), .vertical(.toolbarPaddingVertical))

    addSubview(scrollView)
    addSubview(buttonContainer)

    scrollView.padding(.top, .horizontal).spacing(.bottom, to: buttonContainer)
    buttonContainer.padding(.bottom, .horizontal)

    prefObserver.addAll(.playlistShowMetadata, .playlistShowMetadataInMusicMode) { [unowned self] _ in
      updateTable()
    }

    player.observe(.iinaFileLoaded) { [unowned self] _ in
      updateTable()
      scrollPlayingEntryToCenterIfNeeded()
    }

    player.observe(.iinaPlaylistChanged) { [unowned self] _ in
      playlistTotalLengthIsReady = false
      updateTable()
      updateShuffleBtnStatus()
    }

    player.observe(.iinaLoopStatusChanged) { [unowned self] _ in
      updateLoopBtnStatus()
    }

    // The pane keeps its size while the sidebar is off-screen, so a layout pass is not guaranteed
    // to happen when the list becomes visible. Make sure the playing entry is in view once the
    // sidebar is shown.
    sidebarStatusObserver = NotificationCenter.default.addObserver(
      forName: .iinaSidebarStatusChanged, object: nil, queue: .main
    ) { [weak self] _ in
      self?.scrollToPlayingEntryWhenSidebarShown()
    }

    updateTable()
    scrollPlayingEntryToCenterIfNeeded()
  }

  deinit {
    if let sidebarStatusObserver {
      NotificationCenter.default.removeObserver(sidebarStatusObserver)
    }
  }

  private func update() {
    updateTable()
    updateLoopBtnStatus()
    updateShuffleBtnStatus()
  }

  private func updateTable() {
    guard player.info.state.active else { return }
    player.getPlaylist()
    tableView.reloadData()
  }

  override func layout() {
    super.layout()
    retryPendingScrollToPlayingEntry()
  }

  /// Scrolls the playing entry into the visible list.
  ///
  /// A navigation command such as the keyboard shortcuts for the previous and next entry always
  /// centers the playing entry. Otherwise the list is only scrolled when the playing entry is not
  /// visible at all, which is the case when the pane is created after playback has already started
  /// (opening a file from the welcome or history window) and the entry sits outside the visible
  /// part of a long playlist. Switching entries by clicking the list leaves the list where the
  /// user put it.
  private func scrollPlayingEntryToCenterIfNeeded() {
    let force = player.shouldScrollPlaylistToPlayingEntry
    player.shouldScrollPlaylistToPlayingEntry = false
    scrollPlayingEntryToCenter(force: force)
  }

  private func scrollPlayingEntryToCenter(force: Bool) {
    // The pane has no size while the playlist sidebar is closed, and the table has no rows before
    // the playlist has been loaded, so the request is remembered and retried later instead of
    // being dropped.
    guard scrollView.contentView.bounds.height > 0, tableView.numberOfRows > 0 else {
      deferScrollToPlayingEntry(force: force)
      return
    }

    // Wait until the table has laid out the rows produced by the reload above.
    DispatchQueue.main.async { [weak self] in
      self?.performScrollToPlayingEntry(force: force)
    }
  }

  private func performScrollToPlayingEntry(force: Bool) {
    // Right after a reload the table still reports the geometry of the previous rows, which makes
    // the scroll land on the wrong entry or not move at all, so lay it out eagerly before
    // measuring.
    layoutSubtreeIfNeeded()

    guard let row = playingEntryRow, row < tableView.numberOfRows else {
      // The playlist has not resolved which entry is playing yet; try again when it does, unless
      // there are no entries to scroll to in the first place.
      if tableView.numberOfRows > 0 {
        deferScrollToPlayingEntry(force: force)
      }
      return
    }
    guard force || !isRowVisible(row) else { return }
    guard scrollToCenter(row: row) else {
      // The row geometry is not valid yet; try again on the next layout pass.
      deferScrollToPlayingEntry(force: force)
      return
    }
  }

  private func deferScrollToPlayingEntry(force: Bool) {
    pendingScrollToPlayingEntry = true
    pendingScrollToPlayingEntryIsForced = pendingScrollToPlayingEntryIsForced || force
  }

  /// Brings the playing entry into view after the sidebar is shown, so opening the playlist while
  /// a later entry is playing does not leave that entry outside the visible list.
  private func scrollToPlayingEntryWhenSidebarShown() {
    guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
    if pendingScrollToPlayingEntry {
      retryPendingScrollToPlayingEntry()
    } else {
      scrollPlayingEntryToCenter(force: false)
    }
  }

  private func retryPendingScrollToPlayingEntry() {
    guard pendingScrollToPlayingEntry else { return }
    let force = pendingScrollToPlayingEntryIsForced
    pendingScrollToPlayingEntry = false
    pendingScrollToPlayingEntryIsForced = false
    scrollPlayingEntryToCenter(force: force)
  }

  /// The index of the entry that is currently playing, if any.
  private var playingEntryRow: Int? {
    // `playlist/N/playing` can still point at the previous entry right after a switch, so the
    // authoritative `playlist-pos` is used as a fallback.
    let currentPosition = player.mpv.getInt(MPVProperty.playlistPos)
    return player.info.$playlist.withLock { playlist in
      playlist.firstIndex(where: { $0.isPlaying })
        ?? (playlist.indices.contains(currentPosition) ? currentPosition : nil)
    }
  }

  /// Whether the given row is inside the visible part of the list.
  private func isRowVisible(_ row: Int) -> Bool {
    let visibleRect = scrollView.contentView.bounds
    guard visibleRect.height > 0 else { return false }
    return visibleRect.intersects(tableView.rect(ofRow: row))
  }

  /// Scrolls the list so that the given row is centered, returning `false` if the table has not
  /// laid out its rows yet and the geometry is unusable.
  @discardableResult
  private func scrollToCenter(row: Int) -> Bool {
    let clipView = scrollView.contentView
    let clipHeight = clipView.bounds.height
    guard clipHeight > 0, row >= 0, row < tableView.numberOfRows else { return false }

    let rowRect = tableView.rect(ofRow: row)
    // `bounds.height` can still hold the height from before the last reload, so the last row's
    // frame is preferred as the content height.
    let lastRowMaxY = tableView.rect(ofRow: tableView.numberOfRows - 1).maxY
    let contentHeight = lastRowMaxY > 0 ? lastRowMaxY : tableView.bounds.height
    guard rowRect.height > 0, contentHeight > 0 else { return false }

    let maximumY = max(0, contentHeight - clipHeight)
    let targetY = min(max(rowRect.midY - clipHeight / 2, 0), maximumY)
    clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: targetY))
    scrollView.reflectScrolledClipView(clipView)
    return true
  }

  func updateLoopBtnStatus() {
    guard player.info.state.active else { return }
    let loopMode = player.getLoopMode()
    loopBtn.image = loopMode == .file ? .sf("repeat.1") : .sf("repeat")
    loopBtn.contentTintColor = loopMode == .off ? nil : .controlAccentColor
  }

  func updateShuffleBtnStatus() {
    guard player.info.state.active else { return }
    shuffleBtn.contentTintColor = player.info.isShuffled ? .controlAccentColor : nil
  }

  // MARK: - Total length

  private func showTotalLength() {
    guard let playlistTotalLength, playlistTotalLengthIsReady else { return }
    totalLengthLabel.isHidden = false
    if tableView.numberOfSelectedRows > 0 {
      let info = player.info
      let selectedDuration = info.calculateTotalDuration(tableView.selectedRowIndexes)
      totalLengthLabel.stringValue = String(format: NSLocalizedString("playlist.total_length_with_selected", comment: "%@ of %@ selected"),
                                            VideoTime(selectedDuration).stringRepresentation,
                                            VideoTime(playlistTotalLength).stringRepresentation)
    } else {
      totalLengthLabel.stringValue = String(format: NSLocalizedString("playlist.total_length", comment: "%@ in total"),
                                            VideoTime(playlistTotalLength).stringRepresentation)
    }
  }

  private func hideTotalLength() {
    totalLengthLabel.stringValue = ""
    totalLengthLabel.isHidden = true
  }

  func refreshTotalLength() {
    let totalDuration: Double? = player.info.calculateTotalDuration()
    if let duration = totalDuration {
      playlistTotalLengthIsReady = true
      playlistTotalLength = duration
      DispatchQueue.main.async {
        self.showTotalLength()
      }
    } else {
      DispatchQueue.main.async {
        self.hideTotalLength()
      }
    }
  }

  // MARK: - Actions

  @objc func copy(_ sender: NSMenuItem) {
    copyToPasteboard(tableView, writeRowsWith: tableView.selectedRowIndexes, to: .general)
  }

  @objc func cut(_ sender: NSMenuItem) {
    copy(sender)
    delete(sender)
  }

  @objc func paste(_ sender: NSMenuItem) {
    let dest = tableView.selectedRowIndexes.first ?? 0
    pasteFromPasteboard(row: dest, from: .general)
  }


  @objc func delete(_ sender: NSMenuItem) {
    player.playlistRemove(tableView.selectedRowIndexes)
  }

  @objc func addToPlaylistBtnAction(_ sender: NSButton) {
    addFileMenu.popUp(positioning: nil, at: .zero, in: sender)
  }

  @objc func removeBtnAction(_ sender: NSButton) {
    player.playlistRemove(tableView.selectedRowIndexes)
  }

  @objc func addFileAction(_ sender: AnyObject) {
    Utility.quickMultipleOpenPanel(title: "Add to playlist", canChooseDir: true) { urls in
      let playableFiles = self.player.getPlayableFiles(in: urls)
      if playableFiles.count != 0 {
        self.player.addToPlaylist(paths: playableFiles.map { $0.path },
                                  at: self.player.info.$playlist.withLock { $0.count })
        self.updateTable()
        self.player.sendOSD(.addToPlaylist(playableFiles.count))
      }
    }
  }

  @objc func addURLAction(_ sender: AnyObject) {
    Utility.quickPromptPanel("add_url") { url in
      if Regex.url.matches(url) {
        self.player.appendToPlaylist(url)
        self.updateTable()
        self.player.sendOSD(.addToPlaylist(1))
      } else {
        Utility.showAlert("wrong_url_format")
      }
    }
  }

  @objc func clearPlaylistBtnAction(_ sender: AnyObject) {
    player.clearPlaylist()
    player.sendOSD(.clearPlaylist)
  }

  @objc func loopBtnAction(_ sender: NSButton) {
    player.nextLoopMode()
  }

  @objc func shuffleBtnAction(_ sender: AnyObject) {
    player.toggleShuffle()
  }

  @objc func doubleAction(_ sender: AnyObject) {
    guard tableView.numberOfSelectedRows > 0 else { return }
    player.playFileInPlaylist(tableView.selectedRow)
    tableView.deselectAll(self)
    tableView.reloadData()
  }

  // MARK: - Sorting

  @objc func sortBtnAction(_ sender: NSButton) {
    let menu = NSMenu()
    if #available(macOS 14.0, *) {
      menu.addItem(.sectionHeader(title: NSLocalizedString("playlist.sorting.header", comment: "Sorting")))
    }
    menu.addItem(withTitle: NSLocalizedString("playlist.sorting.filename_ascending", comment: "Filename Ascending"), action: #selector(sortPathAscending), keyEquivalent: "")
    menu.addItem(withTitle: NSLocalizedString("playlist.sorting.filename_descending", comment: "Filename Descending"), action: #selector(sortPathDesecnding), keyEquivalent: "")
    menu.addItem(withTitle: NSLocalizedString("playlist.sorting.path_ascending", comment: "File Path Ascending"), action: #selector(sortPathAscending), keyEquivalent: "")
    menu.addItem(withTitle: NSLocalizedString("playlist.sorting.path_descending", comment: "File Path Descending"), action: #selector(sortPathDesecnding), keyEquivalent: "")
    NSMenu.popUpContextMenu(menu, with: NSApplication.shared.currentEvent!, for: sender)
  }

  @objc func sortNameAscending() { sortName(ascending: true) }
  @objc func sortNameDesecnding() { sortName(ascending: false) }
  @objc func sortPathAscending() { sortPath(ascending: true) }
  @objc func sortPathDesecnding() { sortPath(ascending: false) }

  private func sortName(ascending: Bool) {
    var playlist = player.info.playlist
    playlist.sort(by: {
      let results = $0.filenameForDisplay < $1.filenameForDisplay
      return ascending ? results : !results
    })
    player.playlistReorder(newPlaylist: playlist)
  }

  private func sortPath(ascending: Bool) {
    var playlist = player.info.playlist
    playlist.sort(by: {
      let results = $0.filename < $1.filename
      return ascending ? results : !results
    })
    player.playlistReorder(newPlaylist: playlist)
  }


  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

// MARK: - Table view

extension SidebarPlaylistPane: NSTableViewDelegate, NSTableViewDataSource {
  func numberOfRows(in tableView: NSTableView) -> Int {
    return player.info.$playlist.withLock { $0.count }
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    LayoutValue.tableRowHeight.get()
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    showTotalLength()
  }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let identifier = NSUserInterfaceItemIdentifier("PlaylistRowView")
    let isPlaying = player.info.$playlist.withLock { playlist in
      row < playlist.count && playlist[row].isPlaying
    }
    let rowView: PlaylistRowView
    if let recycled = tableView.makeView(withIdentifier: identifier, owner: self) as? PlaylistRowView {
      rowView = recycled
    } else {
      rowView = PlaylistRowView()
      rowView.identifier = identifier
    }
    rowView.isPlayingItem = isPlaying
    return rowView
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let identifier = tableColumn?.identifier else { return nil }

    let item: MPVPlaylistItem? = player.info.$playlist.withLock { playlist in
      guard row < playlist.count else { return nil }
      return playlist[row]
    }
    guard let item else { return nil }

    if identifier == .thumbnail {
      let view = tableView.makeView(withIdentifier: identifier, owner: self) as? PlaylistThumbnailCellView ?? {
        let cell = PlaylistThumbnailCellView()
        cell.identifier = identifier
        return cell
      }()

      view.update(pane: self, player: player, item: item, row: row)
      return view
    } else if identifier == .trackName {
      let view = tableView.makeView(withIdentifier: identifier, owner: self) as? PlaylistTrackCellView ?? {
        let cell = PlaylistTrackCellView()
        cell.identifier = identifier
        return cell
      }()

      view.update(pane: self, player: player, item: item, row: row)
      return view
    }

    return nil
  }

  // Drag and Drop
  
  func tableView(_ tableView: NSTableView, writeRowsWith rowIndexes: IndexSet, to pboard: NSPasteboard) -> Bool {
    if tableView == tableView {
      copyToPasteboard(tableView, writeRowsWith: rowIndexes, to: pboard)
      return true
    }
    return false
  }

  func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
    tableView.setDropRow(row, dropOperation: .above)
    if info.draggingSource as? NSTableView === tableView {
      return .move
    }
    return player.acceptFromPasteboard(info, isPlaylist: true)
  }

  func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
    if info.draggingSource as? NSTableView === tableView,
      let rowData = info.draggingPasteboard.data(forType: .iinaPlaylistItem),
      let indexSet = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSIndexSet.self, from: rowData) as? IndexSet {
      // Drag & drop within playlistTableView
      var oldIndexOffset = 0, newIndexOffset = 0
      for oldIndex in indexSet {
        if oldIndex < row {
          player.playlistMove(oldIndex + oldIndexOffset, to: row)
          oldIndexOffset -= 1
        } else {
          player.playlistMove(oldIndex, to: row + newIndexOffset)
          newIndexOffset += 1
        }
        Logger.log("Playlist Drag & Drop from \(oldIndex) to \(row)", subsystem: player.subsystem)
      }
      player.postNotification(.iinaPlaylistChanged)
      return true
    }
    // Otherwise, could be copy/cut & paste within playlistTableView
    return pasteFromPasteboard(row: row, from: info.draggingPasteboard)
  }

  func copyToPasteboard(_ tableView: NSTableView, writeRowsWith rowIndexes: IndexSet, to pboard: NSPasteboard) {
    do {
      let indexesData = try NSKeyedArchiver.archivedData(withRootObject: rowIndexes, requiringSecureCoding: true)
      let filePaths = player.info.$playlist.withLock { playlist in
        rowIndexes.map { playlist[$0].filename }
      }
      pboard.declareTypes([.iinaPlaylistItem, .nsFilenames], owner: tableView)
      pboard.setData(indexesData, forType: .iinaPlaylistItem)
      pboard.setPropertyList(filePaths, forType: .nsFilenames)
    } catch {
      // Internal error, archivedData should not fail.
      Logger.log("Failed to copy from playlist to pasteboard: \(error)", level: .error,
                 subsystem: player.subsystem)
    }
  }

  @discardableResult
  func pasteFromPasteboard(row: Int, from pboard: NSPasteboard) -> Bool {
    if let paths = pboard.propertyList(forType: .nsFilenames) as? [String] {
      let playableFiles = Utility.resolveURLs(player.getPlayableFiles(in: paths.map {
        $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : URL(string: $0)!
      }))
      if playableFiles.count == 0 {
        return false
      }
      player.addToPlaylist(paths: playableFiles.map { $0.isFileURL ? $0.path : $0.absoluteString }, at: row)
    } else if let urls = pboard.propertyList(forType: .nsURL) as? [String] {
      player.addToPlaylist(paths: urls, at: row)
    } else if let droppedString = pboard.string(forType: .string), Regex.url.matches(droppedString) {
      player.addToPlaylist(paths: [droppedString], at: row)
    } else {
      return false
    }
    player.postNotification(.iinaPlaylistChanged)
    return true
  }
}

// MARK: - Context menu

extension SidebarPlaylistPane: NSMenuDelegate, NSMenuItemValidation {
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.tag {
    case MenuItemTagCut, MenuItemTagCopy, MenuItemTagDelete:
      return tableView.selectedRow != -1
    case MenuItemTagPaste:
      return NSPasteboard.general.types?.contains(.nsFilenames) ?? false
    default:
      return menuItem.isEnabled
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let selectedRow = tableView.selectedRowIndexes
    let clickedRow = tableView.clickedRow
    var target = IndexSet()

    if clickedRow != -1 {
      if selectedRow.contains(clickedRow) {
        target = selectedRow
      } else {
        target.insert(clickedRow)
      }
    }

    selectedRows = target
    menu.removeAllItems()
    let items = buildMenu(forRows: target).items
    for item in items {
      menu.addItem(item)
    }
  }

  @IBAction func contextMenuPlayNext(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    let current = player.mpv.getInt(MPVProperty.playlistPos)
    var ob = 0  // index offset before current playing item
    var mc = 1  // moved item count, +1 because move to next item of current played one
    for item in selectedRows {
      if item == current { continue }
      if item < current {
        player.playlistMove(item + ob, to: current + mc + ob)
        ob -= 1
      } else {
        player.playlistMove(item, to: current + mc + ob)
      }
      mc += 1
    }
    tableView.deselectAll(nil)
    player.postNotification(.iinaPlaylistChanged)
  }

  @IBAction func contextMenuPlayInNewWindow(_ sender: NSMenuItem) {
    let files = {
      self.player.info.$playlist.withLock { playlist in
        self.selectedRows!.enumerated().map { (_, i) in
          URL(fileURLWithPath: playlist[i].filename)
        }}
    }()
    PlayerCore.newPlayerCore.openURLs(files, shouldAutoLoad: false)
  }

  @IBAction func contextMenuRemove(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    player.playlistRemove(selectedRows)
  }

  @IBAction func contextMenuDeleteFile(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    Logger.log("User chose to delete files from playlist at indexes: \(selectedRows.map{$0})", subsystem: player.subsystem)

    var successes = IndexSet()
    for index in selectedRows {
      let playlistItem = player.info.$playlist.withLock { $0[index] }
      guard !playlistItem.isNetworkResource else { continue }
      let url = URL(fileURLWithPath: playlistItem.filename)
      do {
        Logger.log("Trashing row \(index): \(url.standardizedFileURL)", subsystem: player.subsystem)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        successes.insert(index)
      } catch let error {
        Utility.showAlert("playlist.error_deleting", arguments: [error.localizedDescription])
      }
    }
    if !successes.isEmpty {
      player.playlistRemove(successes)
    }
  }

  @IBAction func contextMenuDeleteFileAfterPlayback(_ sender: NSMenuItem) {
    // WIP
  }

  @IBAction func contextMenuShowInFinder(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    var urls: [URL] = []
    player.info.$playlist.withLock { playlist in
      for index in selectedRows {
        if !playlist[index].isNetworkResource {
          urls.append(URL(fileURLWithPath: playlist[index].filename))
        }
      }
    }
    tableView.deselectAll(nil)
    NSWorkspace.shared.activateFileViewerSelecting(urls)
  }

  @IBAction func contextMenuAddSubtitle(_ sender: NSMenuItem) {
    guard let selectedRows, let index = selectedRows.first else { return }
    let filename = player.info.$playlist.withLock { $0[index].filename }
    let fileURL = URL(fileURLWithPath: filename).deletingLastPathComponent()
    Utility.quickMultipleOpenPanel(title: NSLocalizedString("alert.choose_media_file.title", comment: "Choose Media File"), dir: fileURL, canChooseDir: true) { subURLs in
      for subURL in subURLs {
        guard Utility.supportedFileExt[.sub]!.contains(subURL.pathExtension.lowercased()) else { return }
        self.player.info.$matchedSubs.withLock { $0[filename, default: []].append(subURL) }
      }
      self.tableView.reloadData(forRowIndexes: selectedRows, columnIndexes: IndexSet(integersIn: 0...1))
    }
  }

  @IBAction func contextMenuWrongSubtitle(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    for index in selectedRows {
      let filename = player.info.$playlist.withLock { $0[index].filename }
      player.info.$matchedSubs.withLock { $0[filename]?.removeAll() }
      tableView.reloadData(forRowIndexes: selectedRows, columnIndexes: IndexSet(integersIn: 0...1))
    }
  }

  @IBAction func contextOpenInBrowser(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    selectedRows.forEach { i in
      let info = player.info.playlist[i]
      if info.isNetworkResource, let url = URL(string: info.filename) {
        NSWorkspace.shared.open(url)
      }
    }
  }

  @IBAction func contextCopyURL(_ sender: NSMenuItem) {
    guard let selectedRows else { return }
    let urls = selectedRows.compactMap { i -> String? in
      let info = player.info.playlist[i]
      return info.isNetworkResource ? info.filename : nil
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([urls.joined(separator: "\n") as NSString])
  }

  private func buildMenu(forRows rows: IndexSet) -> NSMenu {
    let result = NSMenu()
    let isSingleItem = rows.count == 1

    if !rows.isEmpty {
      let matchedSubCount = rows.map { index in
        player.info.$playlist.withLock {
          player.info.getMatchedSubs($0[index].filename)?.count ?? 0
        }
      }.reduce(0, +)
      let title: String = isSingleItem ?
        player.info.$playlist.withLock { $0[rows.first!] }.filenameForDisplay:
        String(format: NSLocalizedString("pl_menu.title_multi", comment: "%d Items"), rows.count)

      result.addItem(withTitle: title)
      result.addItem(NSMenuItem.separator())
      if #available(macOS 14.0, *) {
        result.addItem(.sectionHeader(title: NSLocalizedString("pl_menu.playback", comment: "Playback")))
      }
      result.addItem(withTitle: NSLocalizedString("pl_menu.play_next", comment: "Play Next"), action: #selector(self.contextMenuPlayNext(_:)))
      result.addItem(withTitle: NSLocalizedString("pl_menu.play_in_new_window", comment: "Play in New Window"), action: #selector(self.contextMenuPlayInNewWindow(_:)))
      result.addItem(withTitle: NSLocalizedString(isSingleItem ? "pl_menu.remove" : "pl_menu.remove_multi", comment: "Remove"), action: #selector(self.contextMenuRemove(_:)))

      if !player.isInMiniPlayer && (isSingleItem || matchedSubCount != 0) {
        result.addItem(NSMenuItem.separator())
        if #available(macOS 14.0, *) {
          result.addItem(.sectionHeader(title: String(format: NSLocalizedString("pl_menu.subtitles", comment: "Subtitles (%@ loaded)"), matchedSubCount)))
        } else {
          result.addItem(withTitle: String(format: NSLocalizedString("pl_menu.matched_sub", comment: "Matched %d Subtitle(s)"), matchedSubCount))
        }
        if isSingleItem {
          result.addItem(withTitle: NSLocalizedString("pl_menu.add_sub", comment: "Add Subtitle…"), action: #selector(self.contextMenuAddSubtitle(_:)))
        }
        if matchedSubCount != 0 {
          result.addItem(withTitle: NSLocalizedString("pl_menu.wrong_sub", comment: "Wrong Subtitle"), action: #selector(self.contextMenuWrongSubtitle(_:)))
        }
      }

      result.addItem(NSMenuItem.separator())
      // network resources related operations
      let networkCount = player.info.$playlist.withLock { playlist in
        rows.filter { playlist[$0].isNetworkResource }
      }.count
      if networkCount != 0 {
        if #available(macOS 14.0, *) {
          result.addItem(.sectionHeader(title: NSLocalizedString("pl_menu.network_resources", comment: "Network Resources")))
        }
        result.addItem(withTitle: NSLocalizedString("pl_menu.browser", comment: "Open in Browser"), action: #selector(self.contextOpenInBrowser(_:)))
        result.addItem(withTitle: NSLocalizedString(networkCount == 1 ? "pl_menu.copy_url" : "pl_menu.copy_url_multi", comment: "Copy URL(s)"), action: #selector(self.contextCopyURL(_:)))
        result.addItem(NSMenuItem.separator())
      }
      // file related operations
      let localCount = rows.count - networkCount
      if localCount != 0 {
        if #available(macOS 14.0, *) {
          result.addItem(.sectionHeader(title: NSLocalizedString("pl_menu.file_operations", comment: "File Operations")))
        }
        result.addItem(withTitle: NSLocalizedString(localCount == 1 ? "pl_menu.delete" : "pl_menu.delete_multi", comment: "Delete"), action: #selector(self.contextMenuDeleteFile(_:)))
        // result.addItem(withTitle: NSLocalizedString(isSingleItem ? "pl_menu.delete_after_play" : "pl_menu.delete_after_play_multi", comment: "Delete After Playback"), action: #selector(self.contextMenuDeleteFileAfterPlayback(_:)))

        result.addItem(withTitle: NSLocalizedString("pl_menu.show_in_finder", comment: "Show in Finder"), action: #selector(self.contextMenuShowInFinder(_:)))
        result.addItem(NSMenuItem.separator())
      }
    }

    // menu items from plugins
    var hasPluginMenuItems = false
    let filenames = Array(rows)
    let pluginMenuItems = player.plugins.map {
      plugin -> (JavascriptPluginInstance, [JavascriptPluginMenuItem]) in
      if let builder = (plugin.apis["playlist"] as! JavascriptAPIPlaylist).menuItemBuilder?.value,
        let value = builder.call(withArguments: [filenames]),
        value.isObject,
        let items = value.toObject() as? [JavascriptPluginMenuItem] {
        hasPluginMenuItems = true
        return (plugin, items)
      }
      return (plugin, [])
    }
    if hasPluginMenuItems {
      result.addItem(withTitle: NSLocalizedString("pl_menu.plugin", comment: "Plugin"))
      for (plugin, items) in pluginMenuItems {
        for item in items {
          add(menuItemDef: item, to: result, for: plugin)
        }
      }
      result.addItem(NSMenuItem.separator())
    }

    if #available(macOS 14.0, *) {
      result.addItem(.sectionHeader(title: NSLocalizedString("pl_menu.playlist", comment: "Playlist")))
    }
    result.addItem(withTitle: NSLocalizedString("pl_menu.add_file", comment: "Add File"), action: #selector(self.addFileAction(_:)))
    result.addItem(withTitle: NSLocalizedString("pl_menu.add_url", comment: "Add URL"), action: #selector(self.addURLAction(_:)))
    result.addItem(withTitle: NSLocalizedString("pl_menu.clear_playlist", comment: "Clear Playlist"), action: #selector(self.clearPlaylistBtnAction(_:)))
    return result
  }

  @discardableResult
  private func add(menuItemDef item: JavascriptPluginMenuItem,
                   to menu: NSMenu,
                   for plugin: JavascriptPluginInstance) -> NSMenuItem {
    if (item.isSeparator) {
      let item = NSMenuItem.separator()
      menu.addItem(item)
      return item
    }

    let menuItem: NSMenuItem
    if item.action == nil {
      menuItem = menu.addItem(withTitle: item.title, action: nil, target: plugin, obj: item)
    } else {
      menuItem = menu.addItem(withTitle: item.title,
                              action: #selector(plugin.playlistMenuItemAction(_:)),
                              target: plugin,
                              obj: item)
    }

    menuItem.isEnabled = item.enabled
    menuItem.state = item.selected ? .on : .off
    if !item.items.isEmpty {
      menuItem.submenu = NSMenu()
      for submenuItem in item.items {
        add(menuItemDef: submenuItem, to: menuItem.submenu!, for: plugin)
      }
    }
    return menuItem
  }
}


class PlaylistIsChosenCellView: NSTableCellView {
  let label: NSTextField

  override init(frame frameRect: NSRect) {
    self.label = NSTextField(labelWithString: "")
    label.font = .systemFont(ofSize: 10)
    label.translatesAutoresizingMaskIntoConstraints = false
    super.init(frame: frameRect)
    addSubview(label)
    label.padding(.horizontal(0)).center(.y)
  }
  
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}


class PlaylistThumbnailCellView: NSTableCellView {
  private static let placeholderImage: NSImage? = {
    let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
    return NSImage.sf("film", withConfiguration: config)
  }()

  private let thumbnailView: NSImageView
  private let playIndicatorLabel: NSTextField
  private let durationContainer: NSView
  private let durationLabel: NSTextField
  private var thumbnailKey: String?
  /// Identifies the entry this cell is currently showing, so that results of asynchronous lookups
  /// started for a previous entry are discarded once the cell has been reused.
  private var currentFilename: String?

  override init(frame frameRect: NSRect) {
    self.thumbnailView = NSImageView()
    thumbnailView.imageScaling = .scaleProportionallyUpOrDown
    thumbnailView.wantsLayer = true
    thumbnailView.layer?.cornerRadius = 5
    thumbnailView.layer?.masksToBounds = true
    thumbnailView.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
    thumbnailView.contentTintColor = .tertiaryLabelColor
    thumbnailView.translatesAutoresizingMaskIntoConstraints = false

    // The play indicator is drawn on top of the thumbnail, centered on it.
    self.playIndicatorLabel = NSTextField(labelWithString: "")
    playIndicatorLabel.font = .systemFont(ofSize: 18, weight: .semibold)
    playIndicatorLabel.textColor = .white
    playIndicatorLabel.alignment = .center
    playIndicatorLabel.wantsLayer = true
    playIndicatorLabel.layer?.shadowColor = NSColor.black.cgColor
    playIndicatorLabel.layer?.shadowOpacity = 0.8
    playIndicatorLabel.layer?.shadowRadius = 2
    playIndicatorLabel.layer?.shadowOffset = .zero
    playIndicatorLabel.translatesAutoresizingMaskIntoConstraints = false

    // The duration is shown near the bottom edge of the thumbnail, over the image itself.
    self.durationContainer = NSView()
    durationContainer.wantsLayer = true
    durationContainer.layer?.backgroundColor = NSColor.clear.cgColor
    durationContainer.layer?.cornerRadius = 3
    durationContainer.translatesAutoresizingMaskIntoConstraints = false
    durationContainer.isHidden = true

    self.durationLabel = NSTextField(labelWithString: "")
    durationLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    durationLabel.textColor = .white
    // Without a background of its own the text needs a shadow to stay legible over bright images.
    durationLabel.wantsLayer = true
    durationLabel.layer?.shadowColor = NSColor.black.cgColor
    durationLabel.layer?.shadowOpacity = 0.8
    durationLabel.layer?.shadowRadius = 2
    durationLabel.layer?.shadowOffset = .zero
    durationLabel.translatesAutoresizingMaskIntoConstraints = false

    super.init(frame: frameRect)

    addSubview(thumbnailView)
    addSubview(playIndicatorLabel)
    addSubview(durationContainer)
    durationContainer.addSubview(durationLabel)

    thumbnailView.size(width: .thumbnailWidth, height: .thumbnailHeight)
      .padding(.leading(ThumbnailLeadingPadding), .trailing(ThumbnailTrailingPadding))
      .center(.y)

    playIndicatorLabel.center(.x, with: thumbnailView).center(.y, with: thumbnailView)

    durationContainer.center(.x, with: thumbnailView)
      .padding(.bottom(1), from: thumbnailView)
    durationLabel.padding(.horizontal(3), .vertical(1))
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    thumbnailKey = nil
    currentFilename = nil
    thumbnailView.image = Self.placeholderImage
    playIndicatorLabel.stringValue = ""
    durationLabel.stringValue = ""
    durationContainer.isHidden = true
  }

  func update(pane: SidebarPlaylistPane, player: PlayerCore, item: MPVPlaylistItem, row: Int) {
    currentFilename = item.filename
    let pointer = userInterfaceLayoutDirection == .rightToLeft
      ? Constants.String.blackLeftPointingTriangle
      : Constants.String.blackRightPointingTriangle
    playIndicatorLabel.stringValue = item.isPlaying ? pointer : ""
    durationLabel.stringValue = ""
    durationContainer.isHidden = true

    // Thumbnails can only be generated for local files.
    if item.isNetworkResource {
      thumbnailKey = nil
      thumbnailView.image = Self.placeholderImage
    } else {
      let path = item.filename
      thumbnailKey = path
      if let cached = PlaylistThumbnailProvider.shared.memoryCachedThumbnail(forPath: path) {
        thumbnailView.image = cached
      } else {
        thumbnailView.image = Self.placeholderImage
        PlaylistThumbnailProvider.shared.generateThumbnail(forPath: path) { [weak self] image in
          // The cell may have been reused for another item while the thumbnail was being generated.
          guard let self, self.thumbnailKey == path else { return }
          self.thumbnailView.image = image ?? Self.placeholderImage
        }
      }
    }

    // Duration
    player.playlistQueue.async { [weak self] in
      guard let self else { return }
      if let cached = player.info.getCachedVideoDurationAndProgress(item.filename),
         let duration = cached.duration,
         duration > 0 {
        // if FFmpeg got the duration successfully
        DispatchQueue.main.async {
          guard self.currentFilename == item.filename else { return }
          self.durationLabel.stringValue = VideoTime(duration).stringRepresentation
          self.durationContainer.isHidden = false
        }
        pane.refreshTotalLength()
      } else if Preference.bool(for: .prefetchPlaylistVideoDuration) {
        // get related data and schedule a reload
        player.refreshCachedVideoInfo(forVideoPath: item.filename)
        // Only schedule a reload if data was obtained and cached to avoid looping
        if let cached = player.info.getCachedVideoDurationAndProgress(item.filename),
           let duration = cached.duration, duration > 0 {
          // if FFmpeg got the duration successfully
          pane.refreshTotalLength()
          DispatchQueue.main.async {
            pane.tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0...1))
          }
        }
      }
    }
  }
}


class PlaylistTrackCellView: NSTableCellView {
  private static let titleFont = NSFont.systemFont(ofSize: 12)

  /// Height of a single line of the file name. The row is divided into three equal bands, one for
  /// each of the lines the file name can occupy, so the text fills the row and each line is
  /// centered vertically inside its band.
  private static var titleLineHeight: CGFloat {
    LayoutValue.tableRowHeight.get() / 3
  }

  private var prefixBtn: PlaylistPrefixButton!
  private var trackNameLabel: NSTextField!
  private var infoLabel: NSTextField!
  private var prefixWidthConstraint: NSLayoutConstraint!
  private var prefixCenterConstraint: NSLayoutConstraint!
  private var infoConstraints: [NSLayoutConstraint] = []

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)

    self.prefixBtn = PlaylistPrefixButton()
    prefixBtn.translatesAutoresizingMaskIntoConstraints = false

    // A wrapping label needs a definite width to report the height of its wrapped text, so its
    // leading and trailing edges are pinned to the row instead of placed in a stack view.
    self.trackNameLabel = NSTextField(wrappingLabelWithString: "")
    trackNameLabel.font = Self.titleFont
    trackNameLabel.maximumNumberOfLines = 3
    trackNameLabel.lineBreakMode = .byCharWrapping
    trackNameLabel.translatesAutoresizingMaskIntoConstraints = false

    self.infoLabel = ui.label("", font: .boldSystemFont(ofSize: 10), isSecondary: true)

    addSubview(prefixBtn)
    addSubview(trackNameLabel)
    addSubview(infoLabel)

    prefixBtn.padding(.leading(2))
    // The prefix button lines up with the first band of the file name rather than the middle of
    // the row, because the text is aligned to the top of the row.
    prefixCenterConstraint = prefixBtn.centerYAnchor.constraint(
      equalTo: topAnchor, constant: Self.titleLineHeight / 2)
    prefixCenterConstraint.isActive = true
    prefixWidthConstraint = prefixBtn.widthAnchor.constraint(equalToConstant: 0)
    prefixWidthConstraint.isActive = true

    NSLayoutConstraint.activate([
      trackNameLabel.leadingAnchor.constraint(equalTo: prefixBtn.trailingAnchor),
      trackNameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
      trackNameLabel.topAnchor.constraint(equalTo: topAnchor),
      trackNameLabel.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor),
    ])

    infoConstraints = [
      infoLabel.leadingAnchor.constraint(equalTo: trackNameLabel.leadingAnchor),
      infoLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
      infoLabel.topAnchor.constraint(equalTo: trackNameLabel.bottomAnchor, constant: 1),
    ]
    infoLabel.isHidden = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    // The wrapped height depends on the width the row gives the label, so keep it in sync.
    let width = trackNameLabel.frame.width
    if width > 0, abs(trackNameLabel.preferredMaxLayoutWidth - width) > 0.5 {
      trackNameLabel.preferredMaxLayoutWidth = width
      trackNameLabel.invalidateIntrinsicContentSize()
    }
    // The row height changes with the compact UI setting, so keep the prefix button aligned with
    // the first band of the file name.
    let lineHeight = Self.titleLineHeight
    if abs(prefixCenterConstraint.constant - lineHeight / 2) > 0.5 {
      prefixCenterConstraint.constant = lineHeight / 2
    }
  }

  private func setPrefix(_ prefix: String?) {
    if let prefix {
      prefixBtn.isHidden = false
      prefixBtn.text = prefix
      prefixWidthConstraint.isActive = false
    } else {
      prefixBtn.isHidden = true
      prefixWidthConstraint.isActive = true
    }
  }

  private func setAdditionalInfo(_ string: String?) {
    if let string {
      infoLabel.isHidden = false
      infoLabel.stringValue = string
      infoLabel.toolTip = string
      NSLayoutConstraint.activate(infoConstraints)
      // The artist line shares the row height with the file name, so leave room for it.
      trackNameLabel.maximumNumberOfLines = 2
    } else {
      infoLabel.isHidden = true
      infoLabel.stringValue = ""
      NSLayoutConstraint.deactivate(infoConstraints)
      trackNameLabel.maximumNumberOfLines = 3
    }
    trackNameLabel.invalidateIntrinsicContentSize()
  }

  private func setTitle(_ title: String) {
    // The text keeps its original font size, but the line height is expanded so that each of the
    // three possible lines fills a third of the row, and the baseline is raised by half of the
    // extra space so that the glyphs are centered vertically within their band.
    let lineHeight = Self.titleLineHeight
    let naturalLineHeight = ceil(Self.titleFont.ascender - Self.titleFont.descender + Self.titleFont.leading)
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.minimumLineHeight = lineHeight
    paragraphStyle.maximumLineHeight = lineHeight
    paragraphStyle.lineBreakMode = .byCharWrapping
    trackNameLabel.attributedStringValue = NSAttributedString(string: title, attributes: [
      .font: Self.titleFont,
      .paragraphStyle: paragraphStyle,
      .baselineOffset: (lineHeight - naturalLineHeight) / 2,
    ])
    trackNameLabel.toolTip = title
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    setPrefix(nil)
    setAdditionalInfo(nil)
  }

  func update(pane: SidebarPlaylistPane, player: PlayerCore, item: MPVPlaylistItem, row: Int) {
    // file name
    let filename = item.filenameForDisplay
    let displayStr: String = NSString(string: filename).deletingPathExtension

    func getCachedMetadata() -> (artist: String, title: String)? {
      guard Preference.bool(for: .playlistShowMetadata) else { return nil }
      if Preference.bool(for: .playlistShowMetadataInMusicMode) && !player.isInMiniPlayer {
        return nil
      }
      guard let metadata = player.info.getCachedMetadata(item.filename) else { return nil }
      guard let artist = metadata.artist, let title = metadata.title else { return nil }
      return (artist, title)
    }

    if let prefix = player.info.currentVideosInfo.first(where: { $0.path == item.filename })?.prefix,
       !prefix.isEmpty,
       prefix.count <= displayStr.count,  // check whether prefix length > filename length
       prefix.count >= PrefixMinLength,
       filename.count > FilenameMinLength {
      setPrefix(prefix)
      setTitle(String(filename[filename.index(filename.startIndex, offsetBy: prefix.count)...]))
    } else {
      setPrefix(nil)
      setTitle(filename)
    }
    // metadata
    player.playlistQueue.async { [weak self] in
      guard let self else { return }
      if let (artist, title) = getCachedMetadata() {
        DispatchQueue.main.async {
          self.setTitle(title)
          self.setAdditionalInfo(artist)
        }
      }
    }
  }
}


class PlaylistRowView: NSTableRowView {
  /// Whether this row holds the entry that is currently playing. Such a row is tinted with the
  /// accent color so that it stands out from the rest of the list.
  var isPlayingItem = false {
    didSet {
      if oldValue != isPlayingItem {
        needsDisplay = true
      }
    }
  }

  override func drawBackground(in dirtyRect: NSRect) {
    super.drawBackground(in: dirtyRect)
    guard isPlayingItem else { return }
    let rect = bounds.insetBy(dx: 2, dy: 1)
    NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    isPlayingItem = false
    needsDisplay = true
  }
}


class PlaylistPrefixButton: NSButton {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)

    bezelStyle = .smallSquare
    isBordered = false
  }
  
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
  
  var text = "" {
    didSet {
      refresh()
    }
  }

  var isFolded = true {
    didSet {
      refresh()
    }
  }

  override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
    isFolded = !isFolded
    return true
  }

  private func refresh() {
    self.title = isFolded ? "…" : text
  }
}


/// Generates and caches the small video thumbnails shown in the playlist.
///
/// Thumbnails are kept in memory for quick access while the playlist is visible, and written to
/// disk so that opening the playlist again does not require decoding the video a second time.
class PlaylistThumbnailProvider {
  static let shared = PlaylistThumbnailProvider()

  private static let memoryCacheLimit = 200

  private let memoryCache = NSCache<NSString, NSImage>()
  /// Serial queue used for decoding, so that many videos appearing at once do not all decode
  /// at the same time and compete for CPU.
  private let queue = DispatchQueue(label: "com.colliderli.iina.playlistThumbnail", qos: .utility)
  /// Completions waiting for a thumbnail to be generated, keyed by video path. Multiple rows can
  /// refer to the same video, so more than one completion may be waiting for the same path.
  private var pendingRequests: [String: [(NSImage?) -> Void]] = [:]
  /// Videos for which no thumbnail could be generated. Remembering them avoids decoding the
  /// same file again every time the playlist is reloaded.
  private var failedPaths: Set<String> = []
  private let lock = NSLock()

  private init() {
    memoryCache.countLimit = Self.memoryCacheLimit
  }

  private static var cacheDirectory: URL {
    // The version in the name allows the cached images to be discarded when the way they are
    // generated changes, instead of reusing images that no longer match.
    Utility.thumbnailCacheURL.appendingPathComponent("playlist-v4", isDirectory: true)
  }

  /// Returns the thumbnail if it is already in memory, otherwise `nil`. Must be called on the
  /// main thread.
  func memoryCachedThumbnail(forPath path: String) -> NSImage? {
    memoryCache.object(forKey: path as NSString)
  }

  /// Loads the thumbnail for the given video, generating it if necessary. The completion block
  /// is always invoked on the main thread, with `nil` if the thumbnail could not be created.
  func generateThumbnail(forPath path: String, completion: @escaping (NSImage?) -> Void) {
    if let cached = memoryCache.object(forKey: path as NSString) {
      completion(cached)
      return
    }

    lock.lock()
    if failedPaths.contains(path) {
      lock.unlock()
      completion(nil)
      return
    }
    if pendingRequests[path] != nil {
      // Another row already requested this thumbnail. Wait for the same result instead of
      // decoding the video again.
      pendingRequests[path]?.append(completion)
      lock.unlock()
      return
    }
    pendingRequests[path] = [completion]
    lock.unlock()

    let width = Int(LayoutValue.thumbnailWidth.get() * 2)
    queue.async { [weak self] in
      guard let self else { return }

      let rawImage = Self.readFromDisk(path: path)
        ?? FFmpegController.generateThumbnail(forFile: path, atTime: 0, thumbWidth: Int32(width))
      if let rawImage {
        Self.writeToDisk(rawImage, path: path)
      }
      let image = rawImage.map {
        Self.cropToFill($0, aspectRatio: LayoutValue.thumbnailWidth.get() / LayoutValue.thumbnailHeight.get())
      }

      DispatchQueue.main.async {
        self.lock.lock()
        let completions = self.pendingRequests.removeValue(forKey: path) ?? []
        if image == nil {
          self.failedPaths.insert(path)
        }
        self.lock.unlock()
        if let image {
          self.memoryCache.setObject(image, forKey: path as NSString)
        }
        completions.forEach { $0(image) }
      }
    }
  }

  // MARK: - Disk cache

  /// The cache file name includes the size and modification date of the video so that a file
  /// which is replaced by another video of the same name does not show a stale thumbnail.
  private static func cacheFileURL(forPath path: String) -> URL {
    var suffix = ""
    if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
       let size = attributes[.size] as? Int64,
       let date = attributes[.modificationDate] as? Date {
      suffix = "-\(size)-\(Int(date.timeIntervalSince1970))"
    }
    return cacheDirectory.appendingPathComponent("\(path.md5)\(suffix).png")
  }

  private static func readFromDisk(path: String) -> NSImage? {
    let url = cacheFileURL(forPath: path)
    guard FileManager.default.fileExists(atPath: url.path),
          let image = NSImage(contentsOf: url) else { return nil }
    return image
  }

  /// Crops the image around its center so that it fills the given aspect ratio. The thumbnail
  /// cell displays images with a fixed size, so cropping avoids letterboxing bars around videos
  /// whose aspect ratio differs from the cell.
  private static func cropToFill(_ image: NSImage, aspectRatio: CGFloat) -> NSImage {
    guard aspectRatio > 0,
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      return image
    }
    let size = CGSize(width: cgImage.width, height: cgImage.height)
    var rect = CGRect(origin: .zero, size: size)
    let currentRatio = size.width / size.height
    if currentRatio > aspectRatio {
      let width = size.height * aspectRatio
      rect = CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
    } else if currentRatio < aspectRatio {
      let height = size.width / aspectRatio
      rect = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
    } else {
      return image
    }
    guard let cropped = cgImage.cropping(to: rect) else { return image }
    return NSImage(cgImage: cropped, size: rect.size)
  }

  private static func writeToDisk(_ image: NSImage, path: String) {
    let directory = cacheDirectory
    Utility.createDirIfNotExist(url: directory)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: cacheFileURL(forPath: path))
  }
}