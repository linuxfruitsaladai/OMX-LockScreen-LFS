import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root

  property string backgroundPath: ""
  property string videoPosterPath: ""
  property int backgroundVersion: 0
  property bool fingerprintConfigured: false
  property bool fingerprintUnavailable: false
  property bool authenticatingPassword: false
  property string failureMessage: ""
  property int failedAttempts: 0
  property bool inputEnabled: true
  property bool loadBackground: true
  property bool animateBackground: loadBackground
  property string passwordText: ""
  property bool syncingPasswordText: false
  property bool viewReady: false
  property string faceState: "idle"
  property string faceLive: ""
  property bool faceAvailable: false

  readonly property string placeholderText: Commons.I18n.t("lock.enterPassword")
  readonly property int fieldWidth: 381
  readonly property int fieldHeight: 67
  readonly property int outlineThickness: 3
  readonly property int fieldFontSize: Math.round(Style.font.heading * 1.125)
  readonly property int passwordDotFontSize: Math.round(Style.font.heading * 1.33)
  readonly property int passwordDotLetterSpacing: Math.round(Style.font.heading * 0.19)
  // Space to keep clear on each side of the field for the fingerprint icon
  // (icon width plus a gap) so the centered dots never run under it.
  readonly property real fingerprintReserve: fingerprintConfigured ? Math.round(fingerprintIcon.implicitWidth + 12) : 0
  // Shrink the dots to fit once the password outgrows the field, so every
  // keystroke stays visible — otherwise long passwords clip with no feedback.
  readonly property real passwordDotScale: dotMetrics.advanceWidth > 0
    ? Math.min(1, (passwordInput.width - 4) / dotMetrics.advanceWidth)
    : 1
  readonly property bool showPasswordCursor: inputEnabled && !authenticatingPassword && failureMessage.length === 0
  readonly property bool errorState: failureMessage.length > 0
  readonly property var inputBorderSpec: errorState
    ? Border.surfaceSpec("lock", "border-error", Commons.Color.lock.borderError, root.outlineThickness, "border-alpha")
    : Border.surfaceSpec("lock", "border-active", Commons.Color.lock.borderActive, root.outlineThickness, "border-alpha")

  // A video wallpaper shows its still poster: nothing plays behind the lock.
  readonly property bool video: Util.isVideoPath(root.backgroundPath)

  signal submitPassword(string password)
  signal passwordTextEdited(string password)
  signal clearFailureRequested()
  signal wakeRequested()
  signal faceRequested()

  function forcePasswordFocus() {
    passwordInput.forceActiveFocus()
  }

  function clearPassword() {
    passwordTextEdited("")
  }

  // Waking a DPMS-blanked display can stall the compositor for seconds while
  // the monitor modesets, so the wake key's release arrives late and client-side
  // key repeat floods the field with that character. A held key has no business
  // typing a password; only holding Backspace/Delete to clear stays useful.
  function dropsAutoRepeat(key) {
    return key !== Qt.Key_Backspace && key !== Qt.Key_Delete
  }

  function syncPasswordText() {
    if (passwordInput.text === passwordText) return
    syncingPasswordText = true
    passwordInput.text = passwordText
    syncingPasswordText = false
  }

  // The field loses focus while a password is checked (it is disabled then),
  // and forcing focus onto it would not stick until the check ends.
  function restorePasswordFocus() {
    if (inputEnabled && passwordInput.enabled && !passwordInput.activeFocus) forcePasswordFocus()
  }

  onPasswordTextChanged: syncPasswordText()
  onFailedAttemptsChanged: {
    if (!viewReady) return
    if (failedAttempts > 0 && !Style.reduceMotion) {
      shakeAnimation.restart()
      pixelField.pulsePrompt(
        inputField.x + inputField.width * 0.5,
        inputField.y + inputField.height * 0.5,
        true
      )
    } else {
      shakeAnimation.stop()
      shakeTransform.x = 0
    }
  }
  onInputEnabledChanged: {
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }

  // A VT switch, which the NVIDIA driver forces around every suspend, takes the
  // keyboard away and Qt drops the field's focus with it. Nothing gives it back
  // when the keyboard returns, so typing went nowhere until the field was clicked.
  Window.onActiveFocusItemChanged: Qt.callLater(restorePasswordFocus)
  Component.onCompleted: {
    viewReady = true
    syncPasswordText()
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }

  // Measures the masked password at full size; passwordDotScale compares this
  // against the field width to decide how far the dots must shrink to fit.
  TextMetrics {
    id: dotMetrics
    font.family: Style.font.family
    font.pixelSize: root.passwordDotFontSize
    font.letterSpacing: root.passwordDotLetterSpacing
    text: "●".repeat(passwordInput.text.length)
  }

  Rectangle {
    id: backdrop
    anchors.fill: parent
    color: pixelField.palette ? pixelField.palette.bgCss : Commons.Color.background

    readonly property real heroWordmarkHeight: pixelField.computedWordmarkHeight
    readonly property real heroWordmarkGap: Math.round(pixelField.computedCellSize * 4.2)
    readonly property real heroFaceGap: Math.round(root.fieldHeight * 0.36)
    readonly property real heroPromptHeight: (faceTile.visible ? faceTile.height + heroFaceGap : 0) + root.fieldHeight
    readonly property real heroWordmarkBottomY: Math.min(
      Math.round((height + heroWordmarkHeight) / 2),
      height - heroWordmarkGap - heroPromptHeight - 36
    )

    PixelField {
      id: pixelField
      objectName: "lockPixelField"
      anchors.fill: parent
      active: root.animateBackground
      wordmarkBottomY: backdrop.heroWordmarkBottomY
      quietRects: {
        let rects = [{ x: inputField.x, y: inputField.y, w: inputField.width, h: inputField.height }]
        if (faceTile.visible) {
          rects.push({ x: faceTile.x, y: faceTile.y, w: faceTile.width, h: faceTile.height })
        }
        return rects
      }
    }

    MouseArea {
      id: backdropMouse
      property bool hoverWordmark: false
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: hoverWordmark ? Qt.PointingHandCursor : Qt.ArrowCursor
      onPressed: function(mouse) {
        root.wakeRequested()
        root.forcePasswordFocus()
        pixelField.pointerPressed(mouse.x, mouse.y)
      }
      onReleased: function(mouse) {
        pixelField.pointerReleased(mouse.x, mouse.y)
      }
      onPositionChanged: function(mouse) {
        root.wakeRequested()
        hoverWordmark = pixelField.hitTestWordmark(mouse.x, mouse.y)
        pixelField.pointerMoved(mouse.x, mouse.y)
      }
      onExited: {
        hoverWordmark = false
        pixelField.pointerExited()
      }
      onCanceled: {
        hoverWordmark = false
        pixelField.pointerExited()
      }
    }

    // Omafaze: the mark sits above the field and animates while the IR
    // camera looks. Clicking it asks for another scan.
    Rectangle {
      id: faceTile
      width: Math.round(root.fieldHeight * 1.25)
      height: width
      radius: Style.cornerRadius
      color: Commons.Color.lock.background
      anchors.horizontalCenter: inputField.horizontalCenter
      anchors.bottom: inputField.top
      anchors.bottomMargin: backdrop.heroFaceGap
      visible: (root.faceAvailable && root.faceState !== "unavailable") || root.faceState === "success"
      opacity: visible && root.loadBackground ? 1 : 0
      scale: visible && root.loadBackground ? 1 : 0.96
      Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: Style.duration(220); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

      FaceGlyph {
        objectName: "faceIndicator"
        anchors.centerIn: parent
        width: Math.round(parent.width * 0.66)
        height: width
        mode: root.faceState
        opacity: root.faceState === "idle" ? 0.6 : 1
        color: Commons.Color.lock.text
        successColor: Commons.Color.lock.borderActive
        errorColor: Commons.Color.lock.textError
        Behavior on opacity { NumberAnimation { duration: 180 } }
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          root.wakeRequested()
          root.faceRequested()
        }
      }
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: faceTile.horizontalCenter
      anchors.bottom: faceTile.top
      anchors.bottomMargin: Math.round(root.fieldHeight * 0.25)
      visible: faceTile.visible && (root.faceLive !== "" || root.faceState === "scanning" || root.faceState === "attention")
      text: root.faceLive === "turn-left" ? "←  Turn your head left"
        : root.faceLive === "turn-right" ? "Turn your head right  →"
        : root.faceLive === "turn-back" ? "Face the camera again"
        : root.faceState === "attention" ? "Open your eyes and look at the screen" : "Look at the screen"
      color: Commons.Color.lock.text
      opacity: root.faceLive !== "" ? 1 : 0.7
      font.family: Style.font.family
      font.pixelSize: root.faceLive !== "" ? Style.font.body : Style.font.bodySmall
    }

    BorderSurface {
      id: inputField
      width: root.fieldWidth
      height: root.fieldHeight
      anchors.horizontalCenter: parent.horizontalCenter
      y: pixelField.effectiveShowWordmark
        ? (backdrop.heroWordmarkBottomY + backdrop.heroWordmarkGap + (faceTile.visible ? faceTile.height + backdrop.heroFaceGap : 0))
        : (Math.round((backdrop.height - backdrop.heroPromptHeight) / 2) + (faceTile.visible ? faceTile.height + backdrop.heroFaceGap : 0))
      color: Commons.Color.lock.background
      borderSpec: root.inputBorderSpec
      radius: Style.cornerRadius
      clip: true
      opacity: root.loadBackground ? 1 : 0
      scale: root.loadBackground ? 1 : 0.96
      Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: Style.duration(220); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

      transform: Translate {
        id: shakeTransform

        SequentialAnimation on x {
          id: shakeAnimation
          running: false
          NumberAnimation { to: -14; duration: Style.duration(45); easing.type: Easing.OutQuad }
          NumberAnimation { to: 12; duration: Style.duration(65); easing.type: Easing.InOutSine }
          NumberAnimation { to: -8; duration: Style.duration(55); easing.type: Easing.InOutSine }
          NumberAnimation { to: 4; duration: Style.duration(45); easing.type: Easing.InOutSine }
          NumberAnimation { to: 0; duration: Style.duration(40); easing.type: Easing.OutQuad }
        }
      }

      TextInput {
        id: passwordInput
        anchors.fill: parent
        anchors.topMargin: inputField.borderTop
        // Reserve the fingerprint icon's width on both sides so the centered
        // dots stay symmetric and never slide under the icon as they grow.
        anchors.rightMargin: inputField.borderRight + 18 + root.fingerprintReserve
        anchors.bottomMargin: inputField.borderBottom
        anchors.leftMargin: inputField.borderLeft + 18 + root.fingerprintReserve
        verticalAlignment: TextInput.AlignVCenter
        horizontalAlignment: TextInput.AlignHCenter
        activeFocusOnPress: true
        clip: true
        enabled: root.inputEnabled && !root.authenticatingPassword
        readOnly: root.authenticatingPassword
        echoMode: TextInput.Password
        passwordCharacter: "\u25CF"
        passwordMaskDelay: 0
        color: Commons.Color.lock.text
        selectionColor: Commons.Color.lock.selection
        selectedTextColor: Commons.Color.lock.text
        font.family: Style.font.family
        font.pixelSize: text.length > 0 ? Math.max(1, Math.floor(root.passwordDotFontSize * root.passwordDotScale)) : root.fieldFontSize
        font.letterSpacing: text.length > 0 ? root.passwordDotLetterSpacing * root.passwordDotScale : 0
        cursorVisible: activeFocus && root.showPasswordCursor && text.length > 0
        cursorDelegate: Rectangle {
          width: 2
          color: Commons.Color.lock.text
          visible: passwordInput.cursorVisible
        }

        onTextChanged: {
          if (!root.syncingPasswordText) {
            root.passwordTextEdited(text)
            if (text.length > 0) {
              pixelField.pulsePrompt(
                inputField.x + inputField.width * 0.5,
                inputField.y + inputField.height * 0.5,
                false
              )
            }
          }
          if (text.length > 0) {
            root.wakeRequested()
          }
          if (text.length > 0 && root.failureMessage.length > 0) root.clearFailureRequested()
        }

        onAccepted: {
          var submitted = root.passwordText
          root.passwordTextEdited("")
          if (submitted.length > 0) root.submitPassword(submitted)
        }

        Keys.onPressed: function(event) {
          root.wakeRequested()
          if (event.isAutoRepeat && root.dropsAutoRepeat(event.key)) {
            event.accepted = true
            return
          }
          if (event.key === Qt.Key_Escape || (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_U)) {
            root.passwordTextEdited("")
            event.accepted = true
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.fill: passwordInput
        text: root.authenticatingPassword ? Commons.I18n.t("lock.checking") : (root.failureMessage.length > 0 ? root.failureMessage : root.placeholderText)
        visible: passwordInput.text.length === 0
        color: root.authenticatingPassword ? Commons.Color.lock.text : (root.failureMessage.length > 0 ? Commons.Color.lock.textError : Commons.Color.lock.placeholder)
        font.family: Style.font.family
        font.pixelSize: root.fieldFontSize
        font.italic: !root.authenticatingPassword && root.failureMessage.length > 0
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
      }

      // Fingerprint hint pinned inside the field's right edge when a sensor is
      // enrolled, so the user knows they can touch to unlock instead of typing.
      // Matches hyprlock, which draws its fingerprint icon in the same spot.
      // A reader the shell cannot reach crosses out rather than disappears, so
      // it stops inviting touches that can never unlock.
      Text {
        id: fingerprintIcon
        objectName: "fingerprintIndicator"
        textFormat: Text.PlainText
        anchors.right: parent.right
        anchors.rightMargin: inputField.borderRight + 18
        anchors.verticalCenter: parent.verticalCenter
        visible: root.fingerprintConfigured
        text: root.fingerprintUnavailable ? "󰺱" : "󰈷"
        color: root.fingerprintUnavailable ? Commons.Color.lock.textError : Commons.Color.lock.placeholder
        font.family: Style.font.family
        font.pixelSize: Math.round(root.fieldFontSize * 1.1)
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
      }
    }

    // The crossed-out icon has no meaning to a user who has never seen it — it
    // is not intuitive that it signals a broken reader — so the words carry the
    // explanation and the icon only reinforces it.
    Text {
      objectName: "fingerprintUnavailableNotice"
      textFormat: Text.PlainText
      anchors.top: inputField.bottom
      anchors.topMargin: 18
      anchors.horizontalCenter: inputField.horizontalCenter
      visible: root.fingerprintConfigured && root.fingerprintUnavailable
      text: Commons.I18n.t("lock.fingerprintUnavailable")
      color: Commons.Color.lock.textError
      font.family: Style.font.family
      font.pixelSize: Style.font.heading
      font.italic: true
      horizontalAlignment: Text.AlignHCenter
    }
  }
}
