import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Hebrew-only Tanakh reader backed by the offline database built from
// ~/Dev/torah (see scripts/build_data.py). The bar label opens a keyboard
// panel with the current chapter, a book picker, a chapter grid, and full
// text search across all 39 books.
Panel {
  id: root
  moduleName: "tanakh"
  ipcTarget: "tanakh"

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string uiFont: "Noto Sans Hebrew"
  readonly property string verseFont: "Noto Serif Hebrew"
  readonly property string scriptPath: String(Qt.resolvedUrl("scripts/tanakh_ctl.py")).replace("file://", "")
  readonly property int minFont: 12
  readonly property int maxFont: 30
  readonly property int fontPx: {
    var value = Number(root.setting("fontSize", 17))
    if (!isFinite(value)) value = 17
    return Math.round(Math.max(minFont, Math.min(maxFont, value)))
  }

  // ---- Data ---------------------------------------------------------------
  property var books: []
  property bool loaded: false
  property string currentBook: "GEN"
  property string currentBookName: "בראשית"
  property int currentChapter: 1
  property int currentChapterCount: 50
  property var verses: []
  property bool chapterLoading: false
  property int highlightVerse: 0
  property string errorText: ""
  property var pendingChapter: null

  // ---- View state ---------------------------------------------------------
  // "read" | "books" | "chapters"
  property string viewMode: "read"
  property int bookCursor: 0
  property int chapterCursor: 0

  // ---- Search -------------------------------------------------------------
  property string query: ""
  property string searchRequestQuery: ""
  property var searchResults: []
  property int searchTotal: 0
  property int searchCursor: 0
  property bool searching: false
  property bool searchPending: false

  readonly property bool searchActive: query.trim() !== ""
  readonly property int currentBookIdx: bookIndex(currentBook)
  readonly property bool canPrev: currentBookIdx > 0 || currentChapter > 1
  readonly property bool canNext: currentBookIdx < books.length - 1 || currentChapter < currentChapterCount
  readonly property real chapterCellWidth: Style.space(44)

  readonly property string heroTitle: viewMode === "books" ? "תנ״ך" : currentBookName
  readonly property string heroMeta: {
    if (searchActive) {
      if (searching && searchResults.length === 0) return "מחפש…"
      if (searchTotal === 0) return "אין תוצאות"
      if (searchTotal === 1) return "תוצאה אחת"
      return searchTotal > searchResults.length
        ? "מציג " + searchResults.length + " מתוך " + searchTotal + " תוצאות"
        : searchTotal + " תוצאות"
    }
    if (viewMode === "books") return "בחר ספר"
    if (viewMode === "chapters") return "בחר פרק"
    return "פרק " + currentChapter + " מתוך " + currentChapterCount
  }

  // ---- Helpers ------------------------------------------------------------
  function clamp(value, low, high) {
    return Math.max(low, Math.min(high, value))
  }

  function persistSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) entry[key] = values[key]
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function adjustFont(delta) {
    var next = clamp(fontPx + delta, minFont, maxFont)
    if (next !== fontPx) persistSettings({ fontSize: next })
  }

  function bookMeta(id) {
    for (var i = 0; i < books.length; i++) {
      if (books[i].id === id) return books[i]
    }
    return null
  }

  function bookIndex(id) {
    for (var i = 0; i < books.length; i++) {
      if (books[i].id === id) return i
    }
    return 0
  }

  function parseOutput(raw) {
    try {
      return JSON.parse(String(raw || "").trim().split("\n").pop())
    } catch (e) {
      return null
    }
  }

  function scrollItemIntoView(item) {
    if (!panelFlick || !item) return
    var margin = Style.space(6)
    var point = item.mapToItem(panelFlick.contentItem, 0, 0)
    var top = point.y
    var bottom = top + item.height
    var viewTop = panelFlick.contentY
    var viewBottom = viewTop + panelFlick.height
    var maxY = Math.max(0, panelFlick.contentHeight - panelFlick.height)
    if (top < viewTop + margin) panelFlick.contentY = Math.max(0, top - margin)
    else if (bottom > viewBottom - margin) panelFlick.contentY = Math.min(maxY, bottom + margin - panelFlick.height)
  }

  // ---- Init / chapter loading --------------------------------------------
  function ensureInit() {
    if (loaded || initProc.running) return
    errorText = ""
    initProc.running = true
  }

  function applyInit(raw) {
    var data = parseOutput(raw)
    if (!data || !data.ok) {
      errorText = "טעינת הספרייה נכשלה"
      return
    }
    books = data.books || []
    loaded = true
    errorText = ""
    var last = data.last || { book: "GEN", chapter: 1 }
    if (pendingChapter) {
      var pending = pendingChapter
      pendingChapter = null
      requestChapter(pending.book, pending.chapter, pending.verse)
    } else {
      requestChapter(String(last.book || "GEN"), Number(last.chapter || 1), 0)
    }
  }

  function requestChapter(book, chapter, targetVerse) {
    if (!loaded) {
      pendingChapter = { book: book, chapter: chapter, verse: targetVerse || 0 }
      return
    }
    var meta = bookMeta(book)
    if (!meta) return
    chapter = clamp(chapter, 1, meta.chapters)
    currentBook = book
    currentBookName = meta.name
    currentChapter = chapter
    currentChapterCount = meta.chapters
    highlightVerse = targetVerse || 0
    viewMode = "read"
    errorText = ""
    if (chapterProc.running) {
      chapterProc.pending = { book: book, chapter: chapter, verse: targetVerse || 0 }
      return
    }
    chapterProc.command = ["python3", scriptPath, "chapter", book, String(chapter)]
    chapterLoading = true
    chapterProc.running = true
  }

  function applyChapter(raw) {
    chapterLoading = false
    var data = parseOutput(raw)
    if (!data || !data.ok) {
      errorText = data && data.error ? String(data.error) : "טעינת הפרק נכשלה"
      return
    }
    currentBook = data.book
    currentBookName = data.name
    currentChapter = data.chapter
    currentChapterCount = data.chapters
    verses = data.verses || []
    errorText = ""
    var pending = chapterProc.pending
    chapterProc.pending = null
    if (pending) {
      requestChapter(pending.book, pending.chapter, pending.verse)
      return
    }
    Qt.callLater(function() { root.revealChapterStart() })
  }

  function revealChapterStart() {
    if (!panelFlick) return
    if (highlightVerse > 0) {
      for (var i = 0; i < verses.length; i++) {
        if (Number(verses[i][0]) === highlightVerse) {
          var item = verseColumn.children[i]
          if (item) {
            scrollItemIntoView(item)
            return
          }
        }
      }
    }
    panelFlick.contentY = 0
  }

  function stepChapter(delta) {
    var meta = bookMeta(currentBook)
    if (!meta) return
    var idx = bookIndex(currentBook)
    var book = currentBook
    var chapter = currentChapter + delta
    if (chapter < 1) {
      if (idx <= 0) return
      var prev = books[idx - 1]
      book = prev.id
      chapter = prev.chapters
    } else if (chapter > meta.chapters) {
      if (idx >= books.length - 1) return
      var next = books[idx + 1]
      book = next.id
      chapter = 1
    }
    requestChapter(book, chapter, 0)
  }

  // ---- View transitions ---------------------------------------------------
  function openBooks() {
    if (searchField.text !== "") searchField.text = ""
    viewMode = "books"
    bookCursor = clamp(bookIndex(currentBook), 0, Math.max(0, books.length - 1))
    if (panelFlick) panelFlick.contentY = 0
    Qt.callLater(function() {
      if (bookColumn.children[root.bookCursor]) root.scrollItemIntoView(bookColumn.children[root.bookCursor])
    })
    keyCatcher.forceActiveFocus()
  }

  function openChapters() {
    if (searchField.text !== "") searchField.text = ""
    viewMode = "chapters"
    chapterCursor = clamp(currentChapter - 1, 0, Math.max(0, currentChapterCount - 1))
    if (panelFlick) panelFlick.contentY = 0
    Qt.callLater(function() {
      if (chapterGrid.children[root.chapterCursor]) root.scrollItemIntoView(chapterGrid.children[root.chapterCursor])
    })
    keyCatcher.forceActiveFocus()
  }

  function backToRead() {
    viewMode = "read"
    Qt.callLater(function() { root.revealChapterStart() })
    keyCatcher.forceActiveFocus()
  }

  function openBook(index) {
    if (index < 0 || index >= books.length) return
    requestChapter(books[index].id, 1, 0)
    keyCatcher.forceActiveFocus()
  }

  function openChapter(number) {
    requestChapter(currentBook, number, 0)
    keyCatcher.forceActiveFocus()
  }

  // ---- Search -------------------------------------------------------------
  function resetSearch() {
    searchRequestQuery = ""
    searchResults = []
    searchTotal = 0
    searchCursor = 0
    searching = false
    searchPending = false
    errorText = ""
  }

  function scheduleSearch() {
    if (query.trim() === "") {
      searchTimer.stop()
      resetSearch()
      return
    }
    searchTimer.restart()
  }

  function runSearch() {
    var q = query.trim()
    if (q === "") return
    if (searchProc.running) {
      searchPending = true
      return
    }
    searchRequestQuery = q
    searching = true
    errorText = ""
    searchProc.command = ["python3", scriptPath, "search", q]
    searchProc.running = true
  }

  function finishSearch() {
    if (searchPending) {
      searchPending = false
      runSearch()
    }
  }

  function applySearch(raw) {
    var current = query.trim()
    var requested = searchRequestQuery
    var data = parseOutput(raw)
    if (current === "") {
      resetSearch()
      return
    }
    if (requested !== current) {
      finishSearch()
      return
    }
    searching = false
    if (!data || !data.ok) {
      errorText = data && data.error ? String(data.error) : "החיפוש נכשל"
      finishSearch()
      return
    }
    searchResults = data.results || []
    searchTotal = Number(data.total || 0)
    searchCursor = 0
    errorText = ""
    if (panelFlick) panelFlick.contentY = 0
    finishSearch()
  }

  function focusSearch() {
    searchField.forceActiveFocus()
    searchField.cursorPosition = searchField.text.length
  }

  function openSearchResult(index) {
    if (index < 0 || index >= searchResults.length) return
    var result = searchResults[index]
    if (searchField.text !== "") searchField.text = ""
    resetSearch()
    requestChapter(result[0], Number(result[2]), Number(result[3]))
    keyCatcher.forceActiveFocus()
  }

  function moveSearchCursor(delta) {
    if (searchResults.length === 0) return
    searchCursor = clamp(searchCursor + delta, 0, searchResults.length - 1)
    if (resultsColumn.children[searchCursor]) scrollItemIntoView(resultsColumn.children[searchCursor])
  }

  // ---- Cursor movement ----------------------------------------------------
  function moveBookCursor(delta) {
    if (books.length === 0) return
    bookCursor = clamp(bookCursor + delta, 0, books.length - 1)
    if (bookColumn.children[bookCursor]) scrollItemIntoView(bookColumn.children[bookCursor])
  }

  function moveChapterCursor(dx, dy) {
    if (chapterGrid.children.length === 0) return
    var step = dx !== 0 ? dx : dy * Math.max(1, chapterGrid.columns)
    chapterCursor = clamp(chapterCursor + step, 0, chapterGrid.children.length - 1)
    if (chapterGrid.children[chapterCursor]) scrollItemIntoView(chapterGrid.children[chapterCursor])
  }

  function scrollReader(delta) {
    if (!panelFlick) return
    var maxY = Math.max(0, panelFlick.contentHeight - panelFlick.height)
    panelFlick.contentY = clamp(panelFlick.contentY + delta * Style.space(72), 0, maxY)
  }

  function activateCursor() {
    if (searchActive) openSearchResult(searchCursor)
    else if (viewMode === "books") openBook(bookCursor)
    else if (viewMode === "chapters") openChapter(chapterCursor + 1)
  }

  function dismissOrBack() {
    if (searchActive) {
      searchField.text = ""
      resetSearch()
      keyCatcher.forceActiveFocus()
    } else if (viewMode !== "read") {
      backToRead()
    } else {
      root.close()
    }
  }

  function switchPanel(direction) {
    if (bar && typeof bar.switchPanelFrom === "function")
      return bar.switchPanelFrom(root, direction)
    return false
  }

  // ---- Bar widget ---------------------------------------------------------
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    ensureInit()
    if (loaded && verses.length === 0 && !chapterLoading) requestChapter(currentBook, currentChapter, 0)
    if (searchField.text !== "") focusSearch()
    else Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\ue28b"
    fontFamily: root.uiFont
    tooltipText: "תנ״ך · " + root.currentBookName + " " + root.currentChapter
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton && root.loaded) {
        root.open()
        root.openBooks()
      } else {
        root.toggle()
      }
    }
  }

  Process {
    id: initProc
    command: ["python3", root.scriptPath, "init"]
    running: false

    stdout: StdioCollector {
      onStreamFinished: root.applyInit(text)
    }

    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("tanakh", text.trim())
    }
  }

  Process {
    id: chapterProc
    running: false
    property var pending: null

    stdout: StdioCollector {
      onStreamFinished: root.applyChapter(text)
    }

    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("tanakh", text.trim())
    }
  }

  Process {
    id: searchProc
    running: false

    stdout: StdioCollector {
      onStreamFinished: root.applySearch(text)
    }

    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("tanakh", text.trim())
    }
  }

  Timer {
    id: searchTimer
    interval: 160
    repeat: false
    onTriggered: root.runSearch()
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(580))
    contentHeight: panel.fittedContentHeight(outerColumn.implicitHeight, Style.space(650))

    // The reader is Hebrew in every UI language, so its layout is always RTL.
    // Keys are handled directly here (rather than through PanelKeyCatcher) so
    // Left/Right mean the same thing whichever language the shell runs in.
    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        if (searchField.activeFocus) return
        if (event.key === Qt.Key_Escape) {
          root.dismissOrBack()
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          root.switchPanel((event.modifiers & Qt.ShiftModifier) || event.key === Qt.Key_Backtab ? -1 : 1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Left) {
          if (root.viewMode === "chapters") root.moveChapterCursor(1, 0)
          else if (root.viewMode === "read") root.stepChapter(1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Right) {
          if (root.viewMode === "chapters") root.moveChapterCursor(-1, 0)
          else if (root.viewMode === "read") root.stepChapter(-1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Down) {
          if (root.searchActive) root.moveSearchCursor(1)
          else if (root.viewMode === "books") root.moveBookCursor(1)
          else if (root.viewMode === "chapters") root.moveChapterCursor(0, 1)
          else root.scrollReader(1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Up) {
          if (root.searchActive) root.moveSearchCursor(-1)
          else if (root.viewMode === "books") root.moveBookCursor(-1)
          else if (root.viewMode === "chapters") root.moveChapterCursor(0, -1)
          else root.scrollReader(-1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
          root.activateCursor()
          event.accepted = true
          return
        }
        if (event.text === "/") {
          root.focusSearch()
          event.accepted = true
          return
        }
        if (event.text === "b" || event.text === "B") {
          if (root.viewMode === "books") root.backToRead()
          else root.openBooks()
          event.accepted = true
          return
        }
        if (event.text === "c" || event.text === "C") {
          if (root.viewMode === "chapters") root.backToRead()
          else root.openChapters()
          event.accepted = true
          return
        }
        if (event.text === "+" || event.text === "=") {
          root.adjustFont(1)
          event.accepted = true
          return
        }
        if (event.text === "-" || event.text === "_") {
          root.adjustFont(-1)
          event.accepted = true
          return
        }
      }

      Column {
        id: outerColumn
        width: parent.width
        spacing: Style.space(10)

        // ---- Hero (right-aligned for Hebrew) ----
        Item {
          width: parent.width
          implicitHeight: heroColumn.implicitHeight

          Column {
            id: heroColumn
            width: parent.width
            spacing: Style.space(2)

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: root.heroTitle
              color: root.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.title
              font.bold: true
              horizontalAlignment: Text.AlignRight
              elide: Text.ElideRight
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: root.heroMeta
              color: root.dim
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
              font.bold: true
              horizontalAlignment: Text.AlignRight
              elide: Text.ElideRight
            }
          }
        }

        // ---- Search field ----
        TextField {
          id: searchField
          width: parent.width
          placeholderText: "חיפוש בכל התנ״ך…"
          foreground: root.foreground
          font.family: root.uiFont
          font.pixelSize: Style.font.body
          horizontalAlignment: TextInput.AlignRight
          maximumLength: 120
          onTextChanged: {
            root.query = text
            root.scheduleSearch()
          }
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Down) {
              root.moveSearchCursor(1)
              event.accepted = true
              return
            }
            if (event.key === Qt.Key_Up) {
              root.moveSearchCursor(-1)
              event.accepted = true
              return
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              root.openSearchResult(root.searchCursor)
              event.accepted = true
              return
            }
            if (event.key === Qt.Key_Escape) {
              if (searchField.text !== "") {
                searchField.text = ""
              } else {
                keyCatcher.forceActiveFocus()
              }
              event.accepted = true
              return
            }
          }
        }

        // ---- Book / chapter navigation bar ----
        RowLayout {
          width: parent.width
          spacing: Style.space(6)
          layoutDirection: Qt.RightToLeft

          Button {
            text: root.viewMode === "books" ? "חזרה" : "ספרים"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            onClicked: {
              if (root.viewMode === "books") root.backToRead()
              else root.openBooks()
            }
          }

          Button {
            text: root.viewMode === "chapters" ? "חזרה" : "פרקים"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            onClicked: {
              if (root.viewMode === "chapters") root.backToRead()
              else root.openChapters()
            }
          }

          Item { Layout.fillWidth: true }

          Button {
            visible: root.viewMode === "read" && !root.searchActive
            text: "הקודם"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            enabled: root.canPrev
            onClicked: root.stepChapter(-1)
          }

          Button {
            visible: root.viewMode === "read" && !root.searchActive
            text: "הבא"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            enabled: root.canNext
            onClicked: root.stepChapter(1)
          }

          Button {
            text: "הקטן"
            tooltipText: "הקטן טקסט"
            fontSize: Style.font.caption
            horizontalPadding: Style.space(7)
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            enabled: root.fontPx > root.minFont
            onClicked: root.adjustFont(-1)
          }

          Button {
            text: "הגדל"
            tooltipText: "הגדל טקסט"
            fontSize: Style.font.caption
            horizontalPadding: Style.space(7)
            foreground: root.foreground
            fontFamily: root.uiFont
            bordered: true
            enabled: root.fontPx < root.maxFont
            onClicked: root.adjustFont(1)
          }
        }

        // ---- Error ----
        Text {
          visible: root.errorText !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: root.errorText
          color: root.urgent
          font.family: root.uiFont
          font.pixelSize: Style.font.bodySmall
          horizontalAlignment: Text.AlignRight
          wrapMode: Text.WordWrap
        }

        // ---- Scrollable body ----
        Flickable {
          id: panelFlick
          width: parent.width
          height: Math.min(Math.max(contentColumn.implicitHeight, Style.space(100)), Style.space(430))
          contentWidth: width
          contentHeight: contentColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          // Keep the scroll bar in its own gutter instead of over the text.
          readonly property real scrollGutter: interactive
            ? Math.max(panelScroll.width, Style.space(12)) + Style.space(4)
            : Style.space(4)
          ScrollBar.vertical: ScrollBar {
            id: panelScroll
            policy: ScrollBar.AsNeeded
            contentItem: Rectangle {
              implicitWidth: Style.space(6)
              radius: width / 2
              color: root.foreground
              opacity: panelFlick.contentHeight > panelFlick.height ? 0.25 : 0.0
            }
            background: Item { implicitWidth: Style.space(6) }
          }

          Column {
            id: contentColumn
            width: panelFlick.width - panelFlick.scrollGutter
            spacing: Style.space(8)

            // ---- Reader ----
            Column {
              id: verseColumn
              visible: !root.searchActive && root.viewMode === "read"
              width: parent.width
              spacing: Style.space(10)

              Text {
                visible: root.chapterLoading && root.verses.length === 0
                width: parent.width
                textFormat: Text.PlainText
                text: "טוען…"
                color: root.dim
                font.family: root.uiFont
                font.pixelSize: Style.font.body
                horizontalAlignment: Text.AlignRight
              }

              Repeater {
                model: root.verses

                Item {
                  required property var modelData
                  width: verseColumn.width
                  height: verseText.implicitHeight

                  Row {
                    width: parent.width
                    layoutDirection: Qt.RightToLeft
                    spacing: Style.space(8)

                    Text {
                      id: verseNumber
                      textFormat: Text.PlainText
                      text: String(modelData[0])
                      color: root.dim
                      font.family: root.uiFont
                      font.pixelSize: Math.max(Style.font.caption, root.fontPx - 7)
                      width: Style.space(28)
                      topPadding: Style.space(3)
                      horizontalAlignment: Text.AlignRight
                    }

                    Text {
                      id: verseText
                      textFormat: Text.PlainText
                      text: modelData[1]
                      color: Number(modelData[0]) === root.highlightVerse ? Commons.Color.accent : root.foreground
                      font.family: root.verseFont
                      font.pixelSize: root.fontPx
                      lineHeight: 1.3
                      wrapMode: Text.WordWrap
                      horizontalAlignment: Text.AlignRight
                      width: parent.width - verseNumber.width - parent.spacing
                    }
                  }
                }
              }

              Text {
                visible: !root.chapterLoading && root.verses.length === 0 && root.loaded
                width: parent.width
                textFormat: Text.PlainText
                text: "אין טקסט להצגה"
                color: root.dim
                font.family: root.uiFont
                font.pixelSize: Style.font.body
                horizontalAlignment: Text.AlignRight
              }
            }

            // ---- Books ----
            Column {
              id: bookColumn
              visible: !root.searchActive && root.viewMode === "books"
              width: parent.width
              spacing: Style.space(4)

              Repeater {
                model: root.books

                CursorSurface {
                  required property var modelData
                  required property int index
                  width: bookColumn.width
                  height: bookRow.implicitHeight + Style.space(12)
                  hasCursor: root.bookCursor === index
                  foreground: root.foreground

                  Row {
                    id: bookRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Style.space(8)
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    layoutDirection: Qt.RightToLeft
                    spacing: Style.space(8)

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.name
                      color: root.foreground
                      font.family: root.uiFont
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.chapters === 1 ? "פרק אחד" : modelData.chapters + " פרקים"
                      color: root.dim
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.bookCursor = index
                    onClicked: root.openBook(index)
                  }
                }
              }
            }

            // ---- Chapters ----
            Grid {
              id: chapterGrid
              visible: !root.searchActive && root.viewMode === "chapters"
              width: parent.width
              layoutDirection: Qt.RightToLeft
              columns: Math.max(1, Math.floor((width + Style.space(6)) / (root.chapterCellWidth + Style.space(6))))
              spacing: Style.space(6)

              Repeater {
                model: root.currentChapterCount

                Button {
                  required property int index
                  width: root.chapterCellWidth
                  height: Style.space(30)
                  text: String(index + 1)
                  hasCursor: root.chapterCursor === index
                  selected: root.currentChapter === index + 1
                  bordered: true
                  horizontalPadding: Style.space(2)
                  fontSize: Style.font.bodySmall
                  foreground: root.foreground
                  fontFamily: root.uiFont
                  onHovered: function(isHovered) { if (isHovered) root.chapterCursor = index }
                  onClicked: root.openChapter(index + 1)
                }
              }
            }

            // ---- Search results ----
            Column {
              id: searchColumn
              visible: root.searchActive
              width: parent.width
              spacing: Style.space(6)

              Text {
                visible: root.searching || root.searchResults.length === 0
                width: parent.width
                textFormat: Text.PlainText
                text: root.searching ? "מחפש…" : "אין תוצאות"
                color: root.dim
                font.family: root.uiFont
                font.pixelSize: Style.font.bodySmall
                horizontalAlignment: Text.AlignRight
              }

              Column {
                id: resultsColumn
                visible: root.searchResults.length > 0
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: root.searchResults

                  CursorSurface {
                    required property var modelData
                    required property int index
                    width: resultsColumn.width
                    height: resultColumn.implicitHeight + Style.space(12)
                    hasCursor: root.searchCursor === index
                    foreground: root.foreground

                    Column {
                      id: resultColumn
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.leftMargin: Style.space(8)
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(2)

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: modelData[1] + " " + modelData[2] + ":" + modelData[3]
                        color: Commons.Color.accent
                        font.family: root.uiFont
                        font.pixelSize: Style.font.caption
                        font.bold: true
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                      }

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: modelData[4]
                        color: root.foreground
                        font.family: root.verseFont
                        font.pixelSize: Math.max(Style.font.bodySmall + 1, root.fontPx - 2)
                        horizontalAlignment: Text.AlignRight
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                      }
                    }

                    MouseArea {
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onEntered: root.searchCursor = index
                      onClicked: root.openSearchResult(index)
                    }
                  }
                }
              }
            }
          }
        }

        // ---- Footer hint ----
        Text {
          visible: !root.searchActive && root.viewMode === "read"
          width: parent.width
          textFormat: Text.PlainText
          text: "/ חיפוש  ·  B ספרים  ·  C פרקים  ·  + − גודל"
          color: root.dim
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
        }
      }
    }
  }
}
