import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui as Ui
import ".." as SLRoot
import "../ui" as SLUi

Column {
  id: tab

  required property var panel
  required property var strings

  spacing: Style.space(10)

  readonly property string versionLabel: "v" + String((tab.panel.manifest && tab.panel.manifest.version) || "0.9.2")
  readonly property string authorName: String((tab.panel.manifest && tab.panel.manifest.author) || "Carlos Granier")

  // ------------------------------------------------------------------ APP CARD
  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: heroCol.implicitHeight

    Column {
      id: heroCol
      width: parent.width

      Item {
        width: parent.width
        implicitHeight: heroRow.implicitHeight + Style.space(20)

        Row {
          id: heroRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(12)

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(42)
            height: Style.space(42)
            radius: Math.max(4, tab.panel.cornerRadius)
            color: Util.alpha(tab.panel.accentColor, 0.12)
            border.width: 1
            border.color: Util.alpha(tab.panel.accentColor, 0.34)

            SLUi.LensMark {
              anchors.centerIn: parent
              iconSize: Style.space(24)
              inkColor: tab.panel.fgColor
              dotColor: tab.panel.accentColor
            }
          }

          Column {
            width: heroRow.width - Style.space(42) - heroRow.spacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            Row {
              spacing: Style.space(6)

              SLRoot.PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: tab.strings.t("app.title")
                color: tab.panel.fgColor
                font.family: tab.panel.uiFont
                font.pixelSize: Style.font.title
                font.bold: true
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                radius: Math.min(3, tab.panel.cornerRadius)
                color: Util.alpha(tab.panel.accentColor, 0.16)
                border.width: 1
                border.color: Util.alpha(tab.panel.accentColor, 0.38)
                implicitWidth: verText.implicitWidth + Style.space(10)
                implicitHeight: Style.space(18)

                SLRoot.PlainText {
                  id: verText
                  anchors.centerIn: parent
                  text: tab.versionLabel
                  color: tab.panel.accentColor
                  font.family: tab.panel.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                radius: Math.min(3, tab.panel.cornerRadius)
                color: tab.panel.restFill
                border.width: 1
                border.color: tab.panel.hairline
                implicitWidth: licText.implicitWidth + Style.space(10)
                implicitHeight: Style.space(18)

                SLRoot.PlainText {
                  id: licText
                  anchors.centerIn: parent
                  text: tab.strings.t("about.licenseBadge")
                  color: tab.panel.mutedInk
                  font.family: tab.panel.uiFont
                  font.pixelSize: Style.font.caption
                }
              }
            }

            SLRoot.PlainText {
              width: parent.width
              text: tab.strings.t("about.tagline")
              color: tab.panel.secondaryInk
              font.family: tab.panel.uiFont
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: metaRow.implicitHeight + Style.space(14)

        Row {
          id: metaRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(6)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("about.authorLabel") + ":"
            color: tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.authorName
            color: tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            radius: Math.min(3, tab.panel.cornerRadius)
            color: authorHover.hovered ? tab.panel.hoverFill : "transparent"
            border.width: 1
            border.color: authorHover.hovered ? Util.alpha(tab.panel.accentColor, 0.45) : tab.panel.hairline
            implicitWidth: handleText.implicitWidth + Style.space(10)
            implicitHeight: Style.space(18)

            SLRoot.PlainText {
              id: handleText
              anchors.centerIn: parent
              text: "@cgranier"
              color: authorHover.hovered ? tab.panel.accentColor : tab.panel.secondaryInk
              font.family: tab.panel.uiFont
              font.pixelSize: Style.font.caption
            }

            HoverHandler { id: authorHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.panel.openExternalUrl("https://github.com/cgranier")
            }
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: privacyRow.implicitHeight + Style.space(14)

        Row {
          id: privacyRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(6)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰒃"
            color: tab.panel.accentColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
          }

          SLRoot.PlainText {
            width: privacyRow.width - Style.space(22)
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("about.privacyNote")
            color: tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }
        }
      }
    }
  }

  // ------------------------------------------------------------------ LINKS & UPDATES
  SLUi.SectionLabel {
    text: tab.strings.t("about.section.links").toUpperCase()
    labelColor: tab.panel.mutedInk
    uiFont: tab.panel.uiFont
  }

  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: linksCol.implicitHeight

    Column {
      id: linksCol
      width: parent.width

      // GitHub Repo
      Rectangle {
        width: parent.width
        implicitHeight: Style.space(36)
        color: repoHover.hovered ? tab.panel.hoverFill : "transparent"

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰊤"
            color: repoHover.hovered ? tab.panel.accentColor : tab.panel.secondaryInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.body
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("about.githubRepo")
            color: tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
          }
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "cgranier/screenlens"
            color: tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰏌"
            color: repoHover.hovered ? tab.panel.accentColor : tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
          }
        }

        HoverHandler { id: repoHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: tab.panel.openExternalUrl("https://github.com/cgranier/screenlens")
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      // Report Issue
      Rectangle {
        width: parent.width
        implicitHeight: Style.space(36)
        color: issueHover.hovered ? tab.panel.hoverFill : "transparent"

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰋗"
            color: issueHover.hovered ? tab.panel.accentColor : tab.panel.secondaryInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.body
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("about.reportIssue")
            color: tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
          }
        }

        SLRoot.PlainText {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          text: "󰏌"
          color: issueHover.hovered ? tab.panel.accentColor : tab.panel.mutedInk
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.caption
        }

        HoverHandler { id: issueHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: tab.panel.openExternalUrl("https://github.com/cgranier/screenlens/issues")
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      // Check for Updates
      Rectangle {
        width: parent.width
        implicitHeight: Style.space(36)
        color: updHover.hovered ? tab.panel.hoverFill : "transparent"

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.panel.updateAvailable ? "↑" : "󰑐"
            color: tab.panel.updateAvailable ? tab.panel.accentColor : (updHover.hovered ? tab.panel.accentColor : tab.panel.secondaryInk)
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.body
            font.bold: tab.panel.updateAvailable
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.panel.updateAvailable ? tab.strings.t("about.applyUpdate") : tab.strings.t("about.checkUpdates")
            color: tab.panel.updateAvailable ? tab.panel.accentColor : tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
            font.bold: tab.panel.updateAvailable
          }
        }

        SLRoot.PlainText {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.panel.updateChecking
            ? tab.strings.t("settings.updateChecking")
            : (tab.panel.updateAvailable && tab.panel.updateBehind > 0
                ? ("↑ " + Commons.I18n.formatNumber(tab.panel.updateBehind))
                : (!tab.panel.updateManaged ? "dev" : tab.versionLabel))
          color: tab.panel.updateAvailable ? tab.panel.accentColor : tab.panel.mutedInk
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.caption
          font.bold: tab.panel.updateAvailable
        }

        HoverHandler { id: updHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (tab.panel.updateAvailable) tab.panel.applyUpdate()
            else tab.panel.checkForUpdates(true)
          }
        }
      }
    }
  }

  // ------------------------------------------------------------------ SUPPORT
  SLUi.SectionLabel {
    text: tab.strings.t("about.section.support").toUpperCase()
    labelColor: tab.panel.mutedInk
    uiFont: tab.panel.uiFont
  }

  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: supportCol.implicitHeight + Style.space(20)

    Column {
      id: supportCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(12)
      spacing: Style.space(8)

      SLRoot.PlainText {
        width: parent.width
        text: tab.strings.t("about.supportBlurb")
        color: tab.panel.secondaryInk
        font.family: tab.panel.uiFont
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
      }

      Rectangle {
        radius: Math.min(4, tab.panel.cornerRadius)
        color: coffeeHover.hovered ? Util.alpha(tab.panel.accentColor, 0.22) : Util.alpha(tab.panel.accentColor, 0.12)
        border.width: 1
        border.color: coffeeHover.hovered ? tab.panel.accentColor : Util.alpha(tab.panel.accentColor, 0.42)
        implicitWidth: coffeeRow.implicitWidth + Style.space(18)
        implicitHeight: Style.space(30)

        Row {
          id: coffeeRow
          anchors.centerIn: parent
          spacing: Style.space(6)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰅶"
            color: tab.panel.accentColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.body
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("about.buyMeACoffee")
            color: tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
            font.bold: true
          }

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰏌"
            color: tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
          }
        }

        HoverHandler { id: coffeeHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: tab.panel.openExternalUrl("https://buymeacoffee.com/cgranier")
        }
      }
    }
  }
}
