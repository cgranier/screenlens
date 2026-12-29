import QtQuick
import QtQuick.Controls as QQC
import qs.Commons
import ".." as SLRoot

// PlainText-safe structured answer block renderer (headings, bold subheadings,
// nested accent bullets, native scrollable tables with 1-click TSV/CSV copy,
// paragraphs, recessed code blocks with Copy / Run in Terminal, and safe URL pills).
Column {
  id: blockCol

  property var blocks: []
  property var links: []
  property color fgColor: "#e6e9f2"
  property color accentColor: "#7aa2f7"
  property color hairlineColor: Util.alpha(fgColor, 0.14)
  property color hoverFill: Util.alpha(fgColor, 0.10)
  property color mutedInk: Util.alpha(fgColor, 0.56)
  property int cornerRadius: Style.cornerRadius
  property string uiFont: Style.font.menuFamily
  property string copyLabel: "Copy"
  property string copyTsvLabel: "Copy TSV"
  property string copyCsvLabel: "CSV"
  property string runLabel: "Run…"
  property string openLinkLabel: "Open"

  signal copyRequested(string text)
  signal openUrlRequested(string url)
  signal runCommandRequested(string cmd)

  spacing: Style.spacing.xs

  Repeater {
    model: blockCol.blocks
    delegate: Item {
      id: blockItem
      required property var modelData
      width: blockCol.width
      implicitHeight: headingBlock.visible ? headingBlock.implicitHeight
        : (subheadingBlock.visible ? subheadingBlock.implicitHeight
        : (bulletBlock.visible ? bulletBlock.implicitHeight
        : (tableBlock.visible ? tableBlock.implicitHeight
        : (codeBlock.visible ? codeBlock.implicitHeight : paraBlock.implicitHeight))))

      SLRoot.PlainText {
        id: headingBlock
        visible: blockItem.modelData.kind === "heading"
        width: parent.width
        topPadding: Style.space(2)
        text: blockItem.modelData.text
        color: blockCol.fgColor
        font.family: blockCol.uiFont
        font.pixelSize: Style.font.subtitle
        font.bold: true
        wrapMode: Text.Wrap
      }

      SLRoot.PlainText {
        id: subheadingBlock
        visible: blockItem.modelData.kind === "subheading"
        width: parent.width
        topPadding: Style.space(2)
        text: blockItem.modelData.text
        color: blockCol.fgColor
        font.family: blockCol.uiFont
        font.pixelSize: Style.font.body
        font.bold: true
        wrapMode: Text.Wrap
      }

      Item {
        id: bulletBlock
        visible: blockItem.modelData.kind === "bullet"
        width: parent.width
        implicitHeight: bulletBody.implicitHeight
        readonly property real indentPx: Math.max(0, Number(blockItem.modelData.indent || 0)) * Style.space(12)

        SLRoot.PlainText {
          id: bulletMarker
          x: Style.space(2) + bulletBlock.indentPx
          y: 0
          text: blockItem.modelData.lang || "•"
          color: blockCol.accentColor
          font.family: blockCol.uiFont
          font.pixelSize: Style.font.body
          font.bold: true
        }

        SLRoot.PlainText {
          id: bulletBody
          anchors.left: bulletMarker.right
          anchors.leftMargin: Style.space(7)
          anchors.right: parent.right
          text: blockItem.modelData.text
          color: blockCol.fgColor
          font.family: blockCol.uiFont
          font.pixelSize: Style.font.body
          wrapMode: Text.Wrap
        }
      }

      // Native aligned Markdown table card with 1-click TSV (Sheets/Excel), CSV, and Markdown copy
      Rectangle {
        id: tableBlock
        visible: blockItem.modelData.kind === "table"
        width: parent.width
        radius: Math.min(4, blockCol.cornerRadius)
        color: Util.alpha(blockCol.fgColor, 0.05)
        border.width: 1
        border.color: blockCol.hairlineColor
        clip: true
        readonly property var headers: Array.isArray(blockItem.modelData.headers) ? blockItem.modelData.headers : []
        readonly property var rows: Array.isArray(blockItem.modelData.rows) ? blockItem.modelData.rows : []
        readonly property var aligns: Array.isArray(blockItem.modelData.alignments) ? blockItem.modelData.alignments : []
        readonly property var colChars: Array.isArray(blockItem.modelData.colChars) ? blockItem.modelData.colChars : []
        readonly property real charPx: Math.max(7.2, Style.font.bodySmall * 0.62)
        readonly property real colPad: Style.space(16)
        readonly property real totalTableWidth: {
          var sum = 0
          for (var c = 0; c < headers.length; c++) {
            var ch = (c < colChars.length ? Number(colChars[c]) : 10)
            sum += Math.max(Style.space(52), Math.min(Style.space(220), ch * charPx + colPad))
          }
          return Math.max(width - 2, sum)
        }
        function colWidth(colIdx) {
          var ch = (colIdx < colChars.length ? Number(colChars[colIdx]) : 10)
          var natural = Math.max(Style.space(52), Math.min(Style.space(220), ch * charPx + colPad))
          if (headers.length > 0 && totalTableWidth === (width - 2)) {
            var natSum = 0
            for (var c = 0; c < headers.length; c++) {
              var cc = (c < colChars.length ? Number(colChars[c]) : 10)
              natSum += Math.max(Style.space(52), Math.min(Style.space(220), cc * charPx + colPad))
            }
            if (natSum > 0 && natSum < totalTableWidth) {
              return natural * (totalTableWidth / natSum)
            }
          }
          return natural
        }
        function colAlign(colIdx) {
          var a = (colIdx < aligns.length) ? String(aligns[colIdx]) : "left"
          if (a === "right") return Text.AlignRight
          if (a === "center") return Text.AlignHCenter
          return Text.AlignLeft
        }
        implicitHeight: tableHeaderBar.implicitHeight + tableScroll.height + Style.space(10)

        Item {
          id: tableHeaderBar
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.leftMargin: Style.spacing.sm
          anchors.rightMargin: Style.spacing.xs
          anchors.topMargin: Style.space(4)
          implicitHeight: Math.max(tableTitleLbl.implicitHeight, tableActionsRow.implicitHeight)

          SLRoot.PlainText {
            id: tableTitleLbl
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "TABLE · " + tableBlock.rows.length + "×" + tableBlock.headers.length
            color: blockCol.mutedInk
            font.family: blockCol.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.7
          }

          Row {
            id: tableActionsRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            // Primary 1-click TSV copy (splits into real columns in Sheets / Excel / Calc)
            Rectangle {
              radius: Math.min(3, blockCol.cornerRadius)
              color: tsvHover.hovered ? Util.alpha(blockCol.accentColor, 0.26) : Util.alpha(blockCol.accentColor, 0.14)
              border.width: 1
              border.color: tsvHover.hovered ? blockCol.accentColor : Util.alpha(blockCol.accentColor, 0.45)
              implicitWidth: tsvRow.implicitWidth + Style.space(10)
              implicitHeight: tsvRow.implicitHeight + Style.space(4)

              Row {
                id: tsvRow
                anchors.centerIn: parent
                spacing: Style.space(4)

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰓫"
                  color: blockCol.accentColor
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                }

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: blockCol.copyTsvLabel
                  color: blockCol.fgColor
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              HoverHandler { id: tsvHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: blockCol.copyRequested(String(blockItem.modelData.tsv || blockItem.modelData.text || ""))
              }
            }

            // Copy CSV button
            Rectangle {
              radius: Math.min(3, blockCol.cornerRadius)
              color: csvHover.hovered ? blockCol.hoverFill : "transparent"
              border.width: csvHover.hovered ? 1 : 0
              border.color: blockCol.hairlineColor
              implicitWidth: csvLbl.implicitWidth + Style.space(10)
              implicitHeight: csvLbl.implicitHeight + Style.space(4)

              SLRoot.PlainText {
                id: csvLbl
                anchors.centerIn: parent
                text: blockCol.copyCsvLabel
                color: csvHover.hovered ? blockCol.fgColor : blockCol.mutedInk
                font.family: blockCol.uiFont
                font.pixelSize: Style.font.caption
              }

              HoverHandler { id: csvHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: blockCol.copyRequested(String(blockItem.modelData.csv || blockItem.modelData.text || ""))
              }
            }

            // Copy Markdown button
            Rectangle {
              radius: Math.min(3, blockCol.cornerRadius)
              color: mdCopyHover.hovered ? blockCol.hoverFill : "transparent"
              border.width: mdCopyHover.hovered ? 1 : 0
              border.color: blockCol.hairlineColor
              implicitWidth: mdCopyLbl.implicitWidth + Style.space(10)
              implicitHeight: mdCopyLbl.implicitHeight + Style.space(4)

              SLRoot.PlainText {
                id: mdCopyLbl
                anchors.centerIn: parent
                text: blockCol.copyLabel
                color: mdCopyHover.hovered ? blockCol.fgColor : blockCol.mutedInk
                font.family: blockCol.uiFont
                font.pixelSize: Style.font.caption
              }

              HoverHandler { id: mdCopyHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: blockCol.copyRequested(String(blockItem.modelData.text || ""))
              }
            }
          }
        }

        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: tableHeaderBar.bottom
          anchors.topMargin: Style.space(3)
          height: 1
          color: blockCol.hairlineColor
        }

        Flickable {
          id: tableScroll
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: tableHeaderBar.bottom
          anchors.topMargin: Style.space(4)
          anchors.leftMargin: 1
          anchors.rightMargin: 1
          height: tableGridCol.implicitHeight + (contentWidth > width ? Style.space(8) : 0)
          contentWidth: tableBlock.totalTableWidth
          contentHeight: tableGridCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.HorizontalFlick

          QQC.ScrollBar.horizontal: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Column {
            id: tableGridCol
            width: tableBlock.totalTableWidth

            // Header row
            Rectangle {
              width: tableGridCol.width
              color: Util.alpha(blockCol.accentColor, 0.11)
              implicitHeight: hdrRow.implicitHeight + Style.space(8)

              Row {
                id: hdrRow
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width

                Repeater {
                  model: tableBlock.headers
                  delegate: Item {
                    required property var modelData
                    required property int index
                    width: tableBlock.colWidth(index)
                    implicitHeight: hdrCellTxt.implicitHeight

                    SLRoot.PlainText {
                      id: hdrCellTxt
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.leftMargin: Style.space(8)
                      anchors.rightMargin: Style.space(8)
                      text: String(modelData || "")
                      color: blockCol.fgColor
                      font.family: blockCol.uiFont
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      horizontalAlignment: tableBlock.colAlign(index)
                      elide: Text.ElideRight
                    }
                  }
                }
              }

              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Util.alpha(blockCol.accentColor, 0.28)
              }
            }

            // Data rows with subtle zebra striping
            Repeater {
              model: tableBlock.rows
              delegate: Rectangle {
                id: dataRowRect
                required property var modelData
                required property int index
                width: tableGridCol.width
                color: (index % 2 === 1) ? Util.alpha(blockCol.fgColor, 0.035) : "transparent"
                implicitHeight: dataRow.implicitHeight + Style.space(7)

                Row {
                  id: dataRow
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width

                  Repeater {
                    model: dataRowRect.modelData
                    delegate: Item {
                      required property var modelData
                      required property int index
                      width: tableBlock.colWidth(index)
                      implicitHeight: dataCellTxt.implicitHeight

                      SLRoot.PlainText {
                        id: dataCellTxt
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: Style.space(8)
                        anchors.rightMargin: Style.space(8)
                        text: String(modelData || "")
                        color: blockCol.fgColor
                        font.family: blockCol.uiFont
                        font.pixelSize: Style.font.bodySmall
                        horizontalAlignment: tableBlock.colAlign(index)
                        wrapMode: Text.Wrap
                      }
                    }
                  }
                }

                Rectangle {
                  visible: dataRowRect.index < tableBlock.rows.length - 1
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: 1
                  color: Util.alpha(blockCol.fgColor, 0.06)
                }
              }
            }
          }
        }
      }

      Rectangle {
        id: codeBlock
        visible: blockItem.modelData.kind === "code"
        width: parent.width
        radius: Math.min(4, blockCol.cornerRadius)
        color: Util.alpha(blockCol.fgColor, 0.07)
        border.width: 1
        border.color: blockCol.hairlineColor
        implicitHeight: codeHeader.implicitHeight + codeContent.implicitHeight + Style.spacing.sm * 2 + Style.space(6)

        Item {
          id: codeHeader
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.leftMargin: Style.spacing.sm
          anchors.rightMargin: Style.spacing.xs
          anchors.topMargin: Style.space(4)
          implicitHeight: Math.max(codeLangLabel.implicitHeight, codeActionRow.implicitHeight)

          SLRoot.PlainText {
            id: codeLangLabel
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: (blockItem.modelData.lang || "code").toUpperCase()
            color: blockCol.mutedInk
            font.family: blockCol.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.8
          }

          Row {
            id: codeActionRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            // Safe interactive terminal runner for shell snippets (always asks [y/N] in terminal)
            Rectangle {
              id: runCodeBtn
              visible: blockItem.modelData.runnable === true
              radius: Math.min(3, blockCol.cornerRadius)
              color: runCodeHover.hovered ? Util.alpha(blockCol.accentColor, 0.22) : "transparent"
              border.width: runCodeHover.hovered ? 1 : 0
              border.color: Util.alpha(blockCol.accentColor, 0.55)
              implicitWidth: runCodeRow.implicitWidth + Style.space(10)
              implicitHeight: runCodeRow.implicitHeight + Style.space(4)

              Row {
                id: runCodeRow
                anchors.centerIn: parent
                spacing: Style.space(4)

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰆍"
                  color: runCodeHover.hovered ? blockCol.accentColor : blockCol.mutedInk
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                }

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: blockCol.runLabel
                  color: runCodeHover.hovered ? blockCol.fgColor : blockCol.mutedInk
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                }
              }

              HoverHandler { id: runCodeHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: blockCol.runCommandRequested(blockItem.modelData.text)
              }
            }

            Rectangle {
              id: copyCodeBtn
              radius: Math.min(3, blockCol.cornerRadius)
              color: copyCodeHover.hovered ? blockCol.hoverFill : "transparent"
              border.width: copyCodeHover.hovered ? 1 : 0
              border.color: blockCol.hairlineColor
              implicitWidth: copyCodeRow.implicitWidth + Style.space(10)
              implicitHeight: copyCodeRow.implicitHeight + Style.space(4)

              Row {
                id: copyCodeRow
                anchors.centerIn: parent
                spacing: Style.space(4)

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰆏"
                  color: copyCodeHover.hovered ? blockCol.accentColor : blockCol.mutedInk
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                }

                SLRoot.PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: blockCol.copyLabel
                  color: copyCodeHover.hovered ? blockCol.fgColor : blockCol.mutedInk
                  font.family: blockCol.uiFont
                  font.pixelSize: Style.font.caption
                }
              }

              HoverHandler { id: copyCodeHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: blockCol.copyRequested(blockItem.modelData.text)
              }
            }
          }
        }

        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: codeHeader.bottom
          anchors.topMargin: Style.space(3)
          height: 1
          color: Util.alpha(blockCol.fgColor, 0.08)
        }

        SLRoot.PlainText {
          id: codeContent
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: codeHeader.bottom
          anchors.topMargin: Style.spacing.sm + Style.space(2)
          anchors.leftMargin: Style.spacing.sm
          anchors.rightMargin: Style.spacing.sm
          text: blockItem.modelData.text
          color: blockCol.fgColor
          font.family: blockCol.uiFont
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WrapAnywhere
        }
      }

      SLRoot.PlainText {
        id: paraBlock
        visible: blockItem.modelData.kind !== "heading"
          && blockItem.modelData.kind !== "subheading"
          && blockItem.modelData.kind !== "bullet"
          && blockItem.modelData.kind !== "table"
          && blockItem.modelData.kind !== "code"
        width: parent.width
        text: blockItem.modelData.text
        color: blockCol.fgColor
        font.family: blockCol.uiFont
        font.pixelSize: Style.font.body
        wrapMode: Text.Wrap
      }
    }
  }

  // Quiet 1-click Open Link pills when an answer contains validated http/https URLs
  Flow {
    visible: Array.isArray(blockCol.links) && blockCol.links.length > 0
    width: blockCol.width
    topPadding: Style.space(4)
    spacing: Style.space(6)

    Repeater {
      model: Array.isArray(blockCol.links) ? blockCol.links : []
      delegate: Rectangle {
        required property var modelData
        radius: Math.min(3, blockCol.cornerRadius)
        color: linkHover.hovered ? Util.alpha(blockCol.accentColor, 0.20) : Util.alpha(blockCol.fgColor, 0.05)
        border.width: 1
        border.color: linkHover.hovered ? Util.alpha(blockCol.accentColor, 0.60) : blockCol.hairlineColor
        implicitWidth: linkRow.implicitWidth + Style.space(12)
        implicitHeight: linkRow.implicitHeight + Style.space(6)

        Row {
          id: linkRow
          anchors.centerIn: parent
          spacing: Style.space(5)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰏌"
            color: blockCol.accentColor
            font.family: blockCol.uiFont
            font.pixelSize: Style.font.caption
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: blockCol.openLinkLabel + " " + String(modelData.label || modelData.host || "")
            color: blockCol.fgColor
            font.family: blockCol.uiFont
            font.pixelSize: Style.font.caption
            font.bold: linkHover.hovered
          }
        }

        HoverHandler { id: linkHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: blockCol.openUrlRequested(String(modelData.url || ""))
        }
      }
    }
  }
}
