import QtQuick
import qs.Commons
import qs.Ui as Ui
import ".." as SLRoot
import "../ui" as SLUi

Column {
  id: tab

  required property var panel
  required property var strings

  spacing: Style.space(10)

  SLUi.SectionLabel {
    text: tab.strings.t("settings.section.keybind").toUpperCase()
    labelColor: tab.panel.mutedInk
    uiFont: tab.panel.uiFont
  }

  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: hotkeyCardCol.implicitHeight

    Column {
      id: hotkeyCardCol
      width: parent.width

      Item {
        width: parent.width
        implicitHeight: keybindRow.implicitHeight + Style.space(16)

        Row {
          id: keybindRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          spacing: Style.space(6)

          Ui.TextField {
            id: keybindInput
            width: keybindRow.width - recordKbBtn.implicitWidth - applyKbBtn.implicitWidth - keybindRow.spacing * 2
            text: tab.panel.recordingTarget === "main" ? tab.strings.t("settings.recordPressKeys") : tab.panel.keybindDraft
            placeholderText: "SUPER + ALT + A"
            foreground: tab.panel.recordingTarget === "main" ? tab.panel.controlAccent : tab.panel.fgColor
            accent: tab.panel.controlAccent
            onTextEdited: {
              tab.panel.keybindDraft = text
              tab.panel.keybindConflict = null
            }
            onAccepted: tab.panel.applyKeybind()
            Keys.onEscapePressed: tab.panel.close()
          }

          Ui.Button {
            id: recordKbBtn
            foreground: tab.panel.recordingTarget === "main" ? tab.panel.urgentColor : tab.panel.fgColor
            accent: tab.panel.recordingTarget === "main" ? tab.panel.urgentColor : tab.panel.controlAccent
            anchors.verticalCenter: parent.verticalCenter
            iconText: tab.panel.recordingTarget === "main" ? "󰓛" : "󰑋"
            fontSize: Style.font.bodySmall
            bordered: true
            selected: tab.panel.recordingTarget === "main"
            tooltipText: tab.panel.recordingTarget === "main"
              ? tab.strings.t("settings.recordCancel")
              : tab.strings.t("settings.recordShortcut")
            onClicked: tab.panel.startRecordingKeybind("main")
          }

          Ui.Button {
            id: applyKbBtn
            foreground: tab.panel.fgColor
            accent: tab.panel.controlAccent
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("settings.apply")
            fontSize: Style.font.bodySmall
            bordered: true
            selected: true
            onClicked: tab.panel.applyKeybind()
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: voiceKbCol.implicitHeight + Style.space(14)

        Column {
          id: voiceKbCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          spacing: Style.space(6)

          SLRoot.PlainText {
            width: parent.width
            text: tab.strings.t("settings.voiceKeybindLabel")
            color: tab.panel.secondaryInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
          }

          Row {
            id: voiceKeybindRow
            width: parent.width
            spacing: Style.space(6)

            Ui.TextField {
              id: voiceKeybindInput
              width: voiceKeybindRow.width - recordVoiceKbBtn.implicitWidth - applyVoiceKbBtn.implicitWidth - voiceKeybindRow.spacing * 2
              text: tab.panel.recordingTarget === "voice" ? tab.strings.t("settings.recordPressKeys") : tab.panel.voiceKeybindDraft
              placeholderText: "SUPER + ALT + V"
              foreground: tab.panel.recordingTarget === "voice" ? tab.panel.controlAccent : tab.panel.fgColor
              accent: tab.panel.controlAccent
              onTextEdited: {
                tab.panel.voiceKeybindDraft = text
                tab.panel.keybindConflict = null
              }
              onAccepted: tab.panel.applyVoiceKeybind()
              Keys.onEscapePressed: tab.panel.close()
            }

            Ui.Button {
              id: recordVoiceKbBtn
              foreground: tab.panel.recordingTarget === "voice" ? tab.panel.urgentColor : tab.panel.fgColor
              accent: tab.panel.recordingTarget === "voice" ? tab.panel.urgentColor : tab.panel.controlAccent
              anchors.verticalCenter: parent.verticalCenter
              iconText: tab.panel.recordingTarget === "voice" ? "󰓛" : "󰑋"
              fontSize: Style.font.bodySmall
              bordered: true
              selected: tab.panel.recordingTarget === "voice"
              tooltipText: tab.panel.recordingTarget === "voice"
                ? tab.strings.t("settings.recordCancel")
                : tab.strings.t("settings.recordShortcut")
              onClicked: tab.panel.startRecordingKeybind("voice")
            }

            Ui.Button {
              id: applyVoiceKbBtn
              foreground: tab.panel.fgColor
              accent: tab.panel.controlAccent
              anchors.verticalCenter: parent.verticalCenter
              text: tab.strings.t("settings.apply")
              fontSize: Style.font.bodySmall
              bordered: true
              onClicked: tab.panel.applyVoiceKeybind()
            }
          }
        }
      }

      // Live Hyprland conflict banner when a recorded shortcut is already taken
      SLUi.CardDivider {
        visible: !!tab.panel.keybindConflict
        width: parent.width
        dividerColor: tab.panel.rowDivider
      }

      Item {
        visible: !!tab.panel.keybindConflict
        width: parent.width
        implicitHeight: conflictBox.implicitHeight + Style.space(12)

        Rectangle {
          id: conflictBox
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          radius: Math.min(4, tab.panel.cornerRadius)
          color: Util.alpha(tab.panel.urgentColor, 0.14)
          border.width: 1
          border.color: Util.alpha(tab.panel.urgentColor, 0.52)
          implicitHeight: Math.max(conflictTxt.implicitHeight, replaceBindBtn.implicitHeight) + Style.space(12)

          SLRoot.PlainText {
            id: conflictTxt
            anchors.left: parent.left
            anchors.right: replaceBindBtn.left
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: tab.panel.keybindConflict
              ? tab.strings.t("settings.conflictWarning")
                  .arg(String(tab.panel.keybindConflict.chord || ""))
                  .arg(String(tab.panel.keybindConflict.description || ""))
              : ""
            color: tab.panel.fgColor
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }

          Ui.Button {
            id: replaceBindBtn
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            foreground: tab.panel.fgColor
            accent: tab.panel.controlAccent
            text: tab.strings.t("settings.replaceConflict")
            fontSize: Style.font.caption
            bordered: true
            selected: true
            onClicked: tab.panel.replaceConflictingKeybind()
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: Math.max(Style.space(38), voiceAutoLabel.implicitHeight + Style.space(14))

        SLRoot.PlainText {
          id: voiceAutoLabel
          anchors.left: parent.left
          anchors.right: voiceAutoSwitch.left
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.voiceAutoSubmit")
          color: tab.panel.secondaryInk
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }

        Ui.ToggleSwitch {
          id: voiceAutoSwitch
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          checked: tab.panel.cfgVal("voiceAutoSubmit", true) !== false
          foreground: tab.panel.fgColor
          accent: tab.panel.accentColor
          onToggled: tab.panel.patchConfig({ voiceAutoSubmit: !(tab.panel.cfgVal("voiceAutoSubmit", true) !== false) })
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: Math.max(Style.space(38), rebindLabel.implicitHeight + Style.space(14))

        SLRoot.PlainText {
          id: rebindLabel
          anchors.left: parent.left
          anchors.right: rebindSwitch.left
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.rebindHint")
          color: tab.panel.secondaryInk
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }

        Ui.ToggleSwitch {
          id: rebindSwitch
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          checked: tab.panel.rebindExisting
          foreground: tab.panel.fgColor
          accent: tab.panel.accentColor
          onToggled: tab.panel.rebindExisting = !tab.panel.rebindExisting
        }
      }
    }
  }

  SLUi.SectionLabel {
    text: tab.strings.t("settings.section.appearance").toUpperCase()
    labelColor: tab.panel.mutedInk
    uiFont: tab.panel.uiFont
  }

  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: appearanceCardCol.implicitHeight

    Column {
      id: appearanceCardCol
      width: parent.width

      Item {
        width: parent.width
        implicitHeight: Style.space(40)

        SLRoot.PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.section.appearance")
          color: tab.panel.fgColor
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.bodySmall
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          Repeater {
            model: [
              { id: "system", label: tab.strings.t("settings.theme.system") },
              { id: "dark",   label: tab.strings.t("settings.theme.dark") },
              { id: "light",  label: tab.strings.t("settings.theme.light") }
            ]
            delegate: SLUi.PillOption {
              required property var modelData
              label: modelData.label
              fgColor: tab.panel.fgColor
              accentColor: tab.panel.accentColor
              cornerRadius: tab.panel.cornerRadius
              uiFont: tab.panel.uiFont
              active: tab.panel.cfgVal("theme", "system") === modelData.id
              onClicked: tab.panel.patchConfig({ theme: modelData.id })
            }
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: Style.space(38)

        Row {
          anchors.left: parent.left
          anchors.right: blurSwitch.left
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)

          SLRoot.PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰂵"
            color: tab.panel.cfgVal("frostedBlur", false) === true ? tab.panel.accentColor : tab.panel.mutedInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.bodySmall
          }

          SLRoot.PlainText {
            width: parent.width - Style.space(22)
            anchors.verticalCenter: parent.verticalCenter
            text: tab.strings.t("settings.frostedBlur")
            color: tab.panel.secondaryInk
            font.family: tab.panel.uiFont
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Ui.ToggleSwitch {
          id: blurSwitch
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          checked: tab.panel.cfgVal("frostedBlur", false) === true
          foreground: tab.panel.fgColor
          accent: tab.panel.accentColor
          onToggled: tab.panel.setFrostedBlur(!(tab.panel.cfgVal("frostedBlur", false) === true))
        }
      }
    }
  }

  SLUi.SectionLabel {
    text: tab.strings.t("settings.section.capture").toUpperCase()
    labelColor: tab.panel.mutedInk
    uiFont: tab.panel.uiFont
  }

  SLUi.SectionCard {
    width: parent.width
    fill: tab.panel.cardFill
    stroke: tab.panel.cardBorder
    cornerRadius: tab.panel.cornerRadius
    implicitHeight: captureCardCol.implicitHeight

    Column {
      id: captureCardCol
      width: parent.width

      Item {
        width: parent.width
        implicitHeight: Style.space(42)

        SLRoot.PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.section.capture")
          color: tab.panel.fgColor
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.bodySmall
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          SLUi.PillOption {
            icon: "󰴲"
            label: tab.strings.t("mode.lasso")
            fgColor: tab.panel.fgColor
            accentColor: tab.panel.accentColor
            cornerRadius: tab.panel.cornerRadius
            uiFont: tab.panel.uiFont
            active: tab.panel.cfgVal("defaultMode", "lasso") === "lasso"
            onClicked: tab.panel.patchConfig({ defaultMode: "lasso" })
          }

          SLUi.PillOption {
            icon: "󰒉"
            label: tab.strings.t("mode.box")
            fgColor: tab.panel.fgColor
            accentColor: tab.panel.accentColor
            cornerRadius: tab.panel.cornerRadius
            uiFont: tab.panel.uiFont
            active: tab.panel.cfgVal("defaultMode", "lasso") === "box"
            onClicked: tab.panel.patchConfig({ defaultMode: "box" })
          }

          SLUi.PillOption {
            icon: "󰗧"
            label: tab.strings.t("mode.text")
            fgColor: tab.panel.fgColor
            accentColor: tab.panel.accentColor
            cornerRadius: tab.panel.cornerRadius
            uiFont: tab.panel.uiFont
            active: tab.panel.cfgVal("defaultMode", "lasso") === "text"
            onClicked: tab.panel.patchConfig({ defaultMode: "text" })
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: Style.space(42)

        SLRoot.PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.maxImageDim")
          color: tab.panel.fgColor
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.bodySmall
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          Repeater {
            model: [1280, 1920, 2560, 3840]
            delegate: SLUi.PillOption {
              required property int modelData
              label: String(modelData) + "px"
              fontSize: Style.font.caption
              fgColor: tab.panel.fgColor
              accentColor: tab.panel.accentColor
              cornerRadius: tab.panel.cornerRadius
              uiFont: tab.panel.uiFont
              active: Number(tab.panel.cfgVal("maxImageDim", 1920)) === modelData
              onClicked: tab.panel.patchConfig({ maxImageDim: modelData })
            }
          }
        }
      }

      SLUi.CardDivider { width: parent.width; dividerColor: tab.panel.rowDivider }

      Item {
        width: parent.width
        implicitHeight: Style.space(38)

        SLRoot.PlainText {
          anchors.left: parent.left
          anchors.right: autoUpdateSwitch.left
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.strings.t("settings.autoCheckUpdates")
          color: tab.panel.secondaryInk
          font.family: tab.panel.uiFont
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }

        Ui.ToggleSwitch {
          id: autoUpdateSwitch
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          checked: tab.panel.cfgVal("autoCheckUpdates", true) !== false
          foreground: tab.panel.fgColor
          accent: tab.panel.accentColor
          onToggled: tab.panel.patchConfig({
            autoCheckUpdates: !(tab.panel.cfgVal("autoCheckUpdates", true) !== false)
          })
        }
      }
    }
  }
}
