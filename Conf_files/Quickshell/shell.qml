import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Services.Pam

ShellRoot {
	id: root

	// =========================================================================
	// USER CONFIGURATION & TUNING VARIABLES (BLUR, ANIMATIONS & POWER SAVING)
	// =========================================================================
	property bool cfgEnableBlur: !isVM
	property bool cfgEnableAnimations: true
	property int cfgIslandAnimMs: 220
	property int cfgIslandCloseMs: 170
	property int cfgIslandEasing: Easing.OutQuart
	property string cfgSubmenuAnimStyle: "fade"
	property int cfgSubmenuAnimMs: 180
	property int cfgSubmenuSlidePx: 14
	// Wallpaper transition: "swarm" (Silhouette + Swarm patches) | "crossfade" | "zoom" | "none"
	property string cfgWallpaperTransition: "swarm"
	property int cfgWallpaperTransitionMs: 2400
	property real cfgGlassOpacity: 0.58
	property real cfgSolidOpacity: 0.96
	property bool cfgLockKeepAnimated: true
	property int cfgLockBlurMax: 32
	property bool cfgPauseOnFullscreen: true
	property bool cfgPauseOnScreenOff: true
	property int cfgBarAutoCloseMs: 2000
	// =========================================================================

	// === REUSABLE UI COMPONENTS ===
	component QsText: Text { color: root.fg; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }

	component QsLayerWin: PanelWindow {
		required property var modelData
		property bool fullScreen: false
		screen: modelData
		WlrLayershell.exclusionMode: ExclusionMode.Ignore
		anchors { top: true; bottom: fullScreen; left: fullScreen; right: fullScreen }
		color: "transparent"
	}

	component QsScrollCol: Flickable {
		id: scRoot
		property real maxHeight: 380
		property alias spacing: scCol.spacing
		default property alias content: scCol.data
		Layout.fillWidth: true
		implicitHeight: Math.min(maxHeight, scCol.implicitHeight)
		contentWidth: width; contentHeight: scCol.implicitHeight
		interactive: contentHeight > height; clip: true; boundsBehavior: Flickable.StopAtBounds
		onVisibleChanged: { if (!visible) contentY = 0 }
		ColumnLayout { id: scCol; width: scRoot.width; spacing: 8 }
	}

	component QsRing: Canvas {
		id: ringRoot
		property real pct: 0
		property real _lastPct: -1
		property color strokeCol: root.color4
		property color trackCol: root.subtleFillHover
		onPctChanged: { if (visible && (pct <= 0 || pct >= 1 || Math.abs(pct - _lastPct) >= 0.005)) requestPaint() }
		onStrokeColChanged: { if (visible) requestPaint() }
		onTrackColChanged: { if (visible) requestPaint() }
		onWidthChanged: { if (visible) requestPaint() }
		onHeightChanged: { if (visible) requestPaint() }
		onVisibleChanged: { if (visible) requestPaint() }
		onPaint: {
			_lastPct = pct
			var ctx = getContext("2d"); ctx.reset()
			var cx = width / 2, cy = height / 2, r = Math.max(1, Math.min(width, height) / 2 - 3)
			ctx.lineWidth = 2.6; ctx.lineCap = "round"
			ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2, false); ctx.strokeStyle = trackCol.toString(); ctx.stroke()
			if (pct > 0.005) {
				var s = -Math.PI / 2
				ctx.beginPath(); ctx.arc(cx, cy, r, s, s + Math.PI * 2 * Math.min(1, pct), false); ctx.strokeStyle = strokeCol.toString(); ctx.stroke()
			}
		}
	}

	component QsAlbumArt: Rectangle {
		id: artRoot
		property int boxSize: 26
		property int iconSize: 13
		property string artUrl: (root.activePlayer && root.activePlayer.trackArtUrl) ? root.activePlayer.trackArtUrl : ""
		property bool artActive: visible && artUrl !== ""
		implicitWidth: boxSize; implicitHeight: boxSize; width: boxSize; height: boxSize
		color: (artActive && artImg.status === Image.Ready) ? "transparent" : root.color0
		Rectangle { id: artMask; anchors.fill: parent; radius: artRoot.radius; color: "#ffffff"; visible: false; layer.enabled: artRoot.artActive; layer.smooth: true }
		Image {
			id: artImg; anchors.fill: parent; source: artRoot.artActive ? artRoot.artUrl : ""; fillMode: Image.PreserveAspectCrop; visible: artRoot.artActive
			sourceSize: Qt.size(artRoot.boxSize * 2, artRoot.boxSize * 2); asynchronous: true; smooth: true
			layer.enabled: artRoot.artActive; layer.smooth: true
			layer.effect: MultiEffect { maskEnabled: true; maskSource: artMask }
		}
		QsText { anchors.centerIn: parent; visible: artRoot.artUrl === ""; text: "󰝚"; color: root.color4; font.pixelSize: artRoot.iconSize }
	}

	component QsShadow: Item {
		id: shRoot
		property Item target: null
		property real targetRadius: 20
		property bool asChild: false
		z: asChild ? -1 : 0
		visible: root.isHyprland && !root.blurActive && target !== null && target.visible && target.width > 0 && target.height > 0
		x: asChild ? 0 : (target ? target.x : 0)
		y: asChild ? 0 : (target ? target.y : 0)
		width: target ? target.width : 0; height: target ? target.height : 0
		Repeater {
			model: [{ "s": 9, "dy": 5, "a": 0.06 }, { "s": 5, "dy": 3, "a": 0.12 }, { "s": 2, "dy": 2, "a": 0.20 }]
			Rectangle {
				required property var modelData
				x: -modelData.s; y: modelData.dy - modelData.s + 1
				width: shRoot.width + modelData.s * 2; height: shRoot.height + modelData.s * 2
				radius: shRoot.targetRadius + modelData.s
				color: Qt.rgba(0, 0, 0, modelData.a)
			}
		}
	}

	component QsViewTransition: Item {
		id: vtRoot
		property string targetKey: ""
		property string emptyKey: ""
		property string activeKey: emptyKey
		property real slideX: 0
		property real slideY: -8
		property real scaleFrom: 0.97
		property int openMs: root.animMs
		property int closeMs: root.closeMs
		property bool instant: false
		readonly property bool isExiting: outAnim.running
		readonly property bool isClosingToEmpty: activeKey !== emptyKey && targetKey === emptyKey
		readonly property real viewOpacity: vtInner.opacity
		property bool _ready: false
		property real _offX: 0; property real _offY: 0; property real _sc: 1.0
		default property alias content: vtInner.data
		signal settled(string key)

		Component.onCompleted: { activeKey = targetKey; _ready = true }
		function snap() {
			inAnim.stop(); outAnim.stop()
			activeKey = targetKey
			_offX = 0; _offY = 0; _sc = 1.0; vtInner.opacity = 1.0
			settled(activeKey)
		}
		function _applyNext() {
			activeKey = targetKey
			if (activeKey === emptyKey || openMs <= 0 || instant) {
				_offX = 0; _offY = 0; _sc = 1.0; vtInner.opacity = 1.0
				settled(activeKey)
			} else {
				_offX = slideX; _offY = slideY; _sc = scaleFrom; vtInner.opacity = 0.0
				inAnim.restart()
			}
		}
		onTargetKeyChanged: {
			if (!_ready) return
			if (instant || (openMs <= 0 && closeMs <= 0)) { snap(); return }
			if (targetKey === activeKey) {
				if (outAnim.running) { outAnim.stop(); inAnim.restart() }
				return
			}
			if (activeKey === emptyKey || closeMs <= 0) {
				inAnim.stop(); outAnim.stop(); _applyNext()
			} else {
				inAnim.stop(); outAnim.restart()
			}
		}
		Item {
			id: vtInner; anchors.fill: parent
			transform: [
				Translate { x: vtRoot._offX; y: vtRoot._offY },
				Scale { origin.x: vtInner.width / 2; origin.y: 0; xScale: vtRoot._sc; yScale: vtRoot._sc }
			]
		}
		ParallelAnimation {
			id: inAnim
			NumberAnimation { target: vtRoot; property: "_offX"; to: 0; duration: vtRoot.openMs; easing.type: root.cfgIslandEasing }
			NumberAnimation { target: vtRoot; property: "_offY"; to: 0; duration: vtRoot.openMs; easing.type: root.cfgIslandEasing }
			NumberAnimation { target: vtRoot; property: "_sc"; to: 1.0; duration: vtRoot.openMs; easing.type: root.cfgIslandEasing }
			NumberAnimation { target: vtInner; property: "opacity"; to: 1.0; duration: vtRoot.openMs; easing.type: Easing.OutCubic }
			onFinished: vtRoot.settled(vtRoot.activeKey)
		}
		ParallelAnimation {
			id: outAnim
			NumberAnimation { target: vtRoot; property: "_offX"; to: vtRoot.slideX * 0.7; duration: vtRoot.closeMs; easing.type: Easing.InCubic }
			NumberAnimation { target: vtRoot; property: "_offY"; to: vtRoot.slideY * 0.7; duration: vtRoot.closeMs; easing.type: Easing.InCubic }
			NumberAnimation { target: vtRoot; property: "_sc"; to: vtRoot.scaleFrom; duration: vtRoot.closeMs; easing.type: Easing.InCubic }
			NumberAnimation { target: vtInner; property: "opacity"; to: 0.0; duration: vtRoot.closeMs; easing.type: Easing.InCubic }
			onFinished: vtRoot._applyNext()
		}
	}

	component QsWinHover: Loader {
		property bool track: true
		readonly property bool hovered: item ? item.h : false
		anchors.fill: parent
		active: track
		sourceComponent: Item {
			property alias h: hh.hovered
			HoverHandler { id: hh }
		}
	}

	component QsCard: Rectangle {
		property bool hovered: false
		property bool highlighted: false
		property color accentCol: root.color4
		property color borderAccentCol: accentCol.a > 0.5 ? accentCol : root.color4
		Layout.fillWidth: true; radius: 14
		color: highlighted ? (hovered ? root.cardActiveHoverBg : root.cardActiveBg) : (hovered ? root.cardHoverBg : root.cardBg)
		border.width: 1
		border.color: highlighted ? borderAccentCol : (hovered ? root.withAlpha(borderAccentCol, 0.55) : root.cardBorderCol)
		Behavior on color { ColorAnimation { duration: root.hoverMs } }
	}

	component QsIconBox: Rectangle {
		id: ibRoot
		property string icon: ""
		property string iconSource: ""
		property int boxSize: 34
		property int iconSize: 15
		property bool active: false
		property bool hovered: false
		property color accentCol: root.color4
		property color baseBg: active ? accentCol : root.subtleFill
		property color baseFg: active ? root.bg : root.fg
		property color hoverAccent: accentCol.a > 0.5 ? accentCol : (Qt.colorEqual(baseFg, root.fg) ? root.color4 : baseFg)
		property bool isSolid: baseBg.a > 0.5
		implicitWidth: boxSize; implicitHeight: boxSize; width: boxSize; height: boxSize; radius: boxSize >= 34 ? 10 : 9
		color: hovered
			? (iconSource !== "" ? root.withAlpha(hoverAccent, 0.25) : (isSolid ? root.withAlpha(hoverAccent, 0.18) : hoverAccent))
			: baseBg
		border.width: (hovered && (isSolid || iconSource !== "")) ? 1 : 0; border.color: hoverAccent
		Behavior on color { ColorAnimation { duration: root.hoverMs } }
		IconImage { anchors.centerIn: parent; visible: ibRoot.iconSource !== ""; implicitSize: Math.round(ibRoot.boxSize * 0.6); source: ibRoot.iconSource }
		QsText {
			anchors.centerIn: parent; visible: ibRoot.iconSource === ""
			text: ibRoot.icon; font.pixelSize: ibRoot.iconSize; font.bold: true
			color: ibRoot.hovered ? (ibRoot.isSolid ? ibRoot.hoverAccent : root.bg) : ibRoot.baseFg
			Behavior on color { ColorAnimation { duration: root.hoverMs } }
		}
	}

	component QsChip: Rectangle {
		id: chipRoot
		property string text: ""
		property color textCol: root.fg
		property color bgCol: root.subtleFill
		property bool solidAccent: false
		property color hoverBgCol: solidAccent ? root.bg : (Qt.colorEqual(textCol, root.fg) ? root.color4 : textCol)
		property color hoverTextCol: solidAccent ? bgCol : root.bg
		property int fontSize: 10
		property bool boldText: true
		property alias hovered: chipMouse.containsMouse
		signal chipClicked(int button)
		implicitWidth: Math.max(24, chipTxt.implicitWidth + 14); implicitHeight: 22; radius: 7
		color: hovered ? hoverBgCol : bgCol
		border.width: (hovered && solidAccent) ? 1 : 0; border.color: bgCol
		Behavior on color { ColorAnimation { duration: root.hoverMs } }
		QsText { id: chipTxt; anchors.centerIn: parent; text: chipRoot.text; color: chipRoot.hovered ? chipRoot.hoverTextCol : chipRoot.textCol; font.pixelSize: chipRoot.fontSize; font.bold: chipRoot.boldText; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
		MouseArea { id: chipMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => chipRoot.chipClicked(mouse.button) }
	}

	component QsDropHeader: Rectangle {
		id: dhRoot
		property string label: ""
		property string value: ""
		property bool expanded: false
		property alias hovered: dhMouse.containsMouse
		signal toggled()
		Layout.fillWidth: true; implicitHeight: 28; radius: 8
		color: dhMouse.containsMouse ? root.subtleFillHover : "transparent"
		Behavior on color { ColorAnimation { duration: root.hoverMs } }
		RowLayout {
			anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
			QsText { text: dhRoot.label; color: dhMouse.containsMouse ? root.fg : root.color8; font.pixelSize: 11; font.bold: true; Layout.fillWidth: true }
			RowLayout { spacing: 6; QsText { text: dhRoot.value; font.pixelSize: 11; font.bold: true } QsText { text: dhRoot.expanded ? "󰅃" : "󰅀"; color: root.color4; font.pixelSize: 13 } }
		}
		MouseArea { id: dhMouse; anchors.fill: parent; hoverEnabled: true; onClicked: dhRoot.toggled() }
	}

	component QsChipBar: RowLayout {
		id: cbRoot
		property var options: []
		property var currentVal: ""
		property bool numericMatch: false
		property color accentCol: root.color2
		property int fontSize: 10
		signal picked(var val)
		Layout.fillWidth: true; spacing: 5
		Repeater {
			model: cbRoot.options
			Rectangle {
				id: cbChip; required property var modelData
				property bool isCur: cbRoot.numericMatch ? (parseFloat(cbRoot.currentVal) === parseFloat(modelData.v)) : (String(cbRoot.currentVal) === String(modelData.v))
				Layout.fillWidth: true; implicitHeight: 26; radius: 8
				color: isCur ? (cbMouse.containsMouse ? root.withAlpha(cbRoot.accentCol, 0.22) : cbRoot.accentCol) : (cbMouse.containsMouse ? cbRoot.accentCol : root.subtleFill)
				border.width: (isCur && cbMouse.containsMouse) ? 1 : 0; border.color: cbRoot.accentCol
				Behavior on color { ColorAnimation { duration: root.hoverMs } }
				QsText { anchors.centerIn: parent; text: cbChip.modelData.l; color: cbChip.isCur ? (cbMouse.containsMouse ? cbRoot.accentCol : root.bg) : (cbMouse.containsMouse ? root.bg : root.fg); font.pixelSize: cbRoot.fontSize; font.bold: true; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
				MouseArea { id: cbMouse; anchors.fill: parent; hoverEnabled: true; onClicked: cbRoot.picked(cbChip.modelData.v) }
			}
		}
	}

	component QsOptList: ColumnLayout {
		id: olRoot
		property var options: []
		property var currentVal: ""
		property int rowHeight: 28
		signal picked(var val)
		Layout.fillWidth: true; spacing: 4
		Repeater {
			model: olRoot.options
			Rectangle {
				id: olRow; required property var modelData
				property bool isCur: String(olRoot.currentVal) === String(modelData.v)
				Layout.fillWidth: true; implicitHeight: olRoot.rowHeight; radius: 8
				color: olMouse.containsMouse ? root.color4 : (isCur ? root.withAlpha(root.color4, 0.25) : root.subtleFill)
				border.width: isCur && !olMouse.containsMouse ? 1 : 0; border.color: root.color4
				Behavior on color { ColorAnimation { duration: root.hoverMs } }
				RowLayout {
					anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
					QsText { text: olRow.modelData.l; color: olMouse.containsMouse ? root.bg : (olRow.isCur ? root.color4 : root.fg); font.pixelSize: 11; font.bold: olRow.isCur || olMouse.containsMouse; Layout.fillWidth: true; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
					QsText { visible: olRow.isCur; text: "Active"; color: olMouse.containsMouse ? root.bg : root.color2; font.pixelSize: 10; font.bold: true }
				}
				MouseArea { id: olMouse; anchors.fill: parent; hoverEnabled: true; onClicked: olRoot.picked(olRow.modelData.v) }
			}
		}
	}

	component QsInlineInput: QsCard {
		id: inRoot
		property string displayText: ""
		property string placeholder: ""
		property string icon: "󰏫"
		property string confirmIcon: "󰄬"
		property bool editing: false
		property bool secret: false
		signal editRequested()
		signal submitted(string value)
		signal cancelled()
		implicitHeight: 44
		hovered: !editing && (inCardMouse.containsMouse || inIconMouse.containsMouse)
		border.color: editing ? root.color4 : (hovered ? root.withAlpha(root.color4, 0.55) : root.cardBorderCol)
		function focusInput() { if (!inField.activeFocus) inField.forceActiveFocus() }
		function clearText() { inField.text = "" }
		MouseArea { anchors.fill: parent }
		RowLayout {
			anchors { fill: parent; margins: 6 } spacing: 8
			QsIconBox {
				boxSize: 32; active: inRoot.editing
				icon: inRoot.editing ? inRoot.confirmIcon : inRoot.icon
				baseFg: inRoot.editing ? root.bg : root.color4
				hovered: inRoot.editing ? inIconMouse.containsMouse : (inIconMouse.containsMouse || inRoot.hovered)
				MouseArea {
					id: inIconMouse; anchors.fill: parent; hoverEnabled: true
					onClicked: {
						if (inRoot.editing) { let v = inField.text; inField.text = ""; inRoot.submitted(v) }
						else { inField.text = ""; inRoot.editRequested() }
					}
				}
			}
			Item {
				Layout.fillWidth: true; Layout.fillHeight: true
				QsText { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; visible: !inRoot.editing; text: inRoot.displayText; font.pixelSize: 11; font.bold: true; elide: Text.ElideRight }
				MouseArea { id: inCardMouse; anchors.fill: parent; visible: !inRoot.editing; hoverEnabled: true; onClicked: { inField.text = ""; inRoot.editRequested() } }
				QsText { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; visible: inRoot.editing && inField.text === ""; text: inRoot.placeholder; color: root.color8; font.pixelSize: 10; elide: Text.ElideRight }
				TextInput {
					id: inField; visible: inRoot.editing; anchors.fill: parent; verticalAlignment: Text.AlignVCenter; clip: true
					color: root.fg; echoMode: inRoot.secret ? TextInput.Password : TextInput.Normal; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11
					Keys.onEscapePressed: { text = ""; inRoot.cancelled() }
					onAccepted: { let v = text; text = ""; inRoot.submitted(v) }
				}
			}
		}
	}

	component QsTile: QsCard {
		id: tileRoot
		property string icon: ""
		property string iconSource: ""
		property string title: ""
		property string sub: ""
		property string extra: ""
		property string rightText: ""
		property bool active: false
		property bool interactive: true
		property bool splitIconClick: false
		property bool rightChip: false
		property color hoverAccentCol: accentCol.a > 0.5 ? accentCol : (Qt.colorEqual(iconFg, root.fg) ? root.color4 : iconFg)
		property color iconFg: active ? root.bg : root.fg
		property color subCol: active ? hoverAccentCol : root.color8
		property color rightCol: root.color4
		signal tileClicked(int button)
		signal iconClicked(int button)
		signal rightClicked(int button)
		implicitHeight: extra !== "" ? 64 : 52
		borderAccentCol: hoverAccentCol
		hovered: interactive && (tMouse.containsMouse || tIconMouse.containsMouse || (tRightChip.visible && tRightChip.hovered))
		MouseArea { id: tMouse; anchors.fill: parent; enabled: tileRoot.interactive; hoverEnabled: tileRoot.interactive; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => tileRoot.tileClicked(mouse.button) }
		QsIconBox {
			id: tSq; anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
			icon: tileRoot.icon; iconSource: tileRoot.iconSource; active: tileRoot.active
			accentCol: tileRoot.accentCol; baseFg: tileRoot.iconFg
			hovered: tileRoot.interactive && (tileRoot.splitIconClick ? tIconMouse.containsMouse : tileRoot.hovered)
			MouseArea { id: tIconMouse; anchors.fill: parent; enabled: tileRoot.interactive && tileRoot.splitIconClick; hoverEnabled: enabled; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => tileRoot.iconClicked(mouse.button) }
		}
		QsChip { id: tRightChip; visible: tileRoot.rightChip && tileRoot.rightText !== ""; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } text: tileRoot.rightText; textCol: tileRoot.rightCol; onChipClicked: btn => tileRoot.rightClicked(btn) }
		QsText { id: tRightTxt; visible: !tileRoot.rightChip && tileRoot.rightText !== ""; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } text: tileRoot.rightText; color: tileRoot.rightCol; font.pixelSize: 10; font.bold: true }
		ColumnLayout {
			anchors { left: tSq.right; leftMargin: 8; right: tRightChip.visible ? tRightChip.left : (tRightTxt.visible ? tRightTxt.left : parent.right); rightMargin: 8; verticalCenter: parent.verticalCenter }
			spacing: 1
			QsText { text: tileRoot.title; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
			QsText { visible: tileRoot.sub !== ""; text: tileRoot.sub; color: tileRoot.subCol; font.pixelSize: 10; Layout.fillWidth: true; elide: Text.ElideRight }
			QsText { visible: tileRoot.extra !== ""; text: tileRoot.extra; color: root.color8; font.pixelSize: 10; Layout.fillWidth: true; elide: Text.ElideMiddle }
		}
	}

	component QsBar: QsCard {
		id: barRoot
		property string icon: ""
		property string label: ""
		property int pct: 0
		property string rightText: pct + "%"
		property color iconBg: root.withAlpha(accentCol, 0.22)
		property color iconFg: accentCol
		property bool interactive: false
		signal iconClicked(int button)
		signal barPressed(int button, real ratio)
		signal barMoved(real ratio)
		implicitHeight: 46
		hovered: interactive && (bCardMouse.containsMouse || bIconMouse.containsMouse || bSliderMouse.containsMouse)
		MouseArea { id: bCardMouse; anchors.fill: parent; enabled: barRoot.interactive; hoverEnabled: barRoot.interactive; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => barRoot.barPressed(mouse.button, -1) }
		QsIconBox {
			id: bSq; anchors { left: parent.left; leftMargin: 7; verticalCenter: parent.verticalCenter }
			icon: barRoot.icon; iconSize: 16; hovered: barRoot.interactive && bIconMouse.containsMouse
			baseBg: barRoot.iconBg; baseFg: barRoot.iconFg
			accentCol: barRoot.iconBg.a > 0.5 ? barRoot.iconBg : barRoot.iconFg
			MouseArea { id: bIconMouse; anchors.fill: parent; enabled: barRoot.interactive; hoverEnabled: enabled; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => barRoot.iconClicked(mouse.button) }
		}
		Rectangle {
			anchors { left: bSq.right; leftMargin: 7; right: parent.right; rightMargin: 7; verticalCenter: parent.verticalCenter }
			height: 30; radius: 9; clip: true; color: bSliderMouse.containsMouse ? root.subtleFillHover : root.subtleFill
			border.width: bSliderMouse.containsMouse ? 1 : 0; border.color: root.withAlpha(barRoot.accentCol, 0.65)
			Rectangle { width: parent.width * Math.max(0, Math.min(1, barRoot.pct / 100.0)); height: parent.height; radius: 9; color: root.withAlpha(barRoot.accentCol, bSliderMouse.containsMouse ? 0.90 : 0.78) }
			QsText { anchors { left: parent.left; leftMargin: 10; right: bRightTxt.left; rightMargin: 8; verticalCenter: parent.verticalCenter } text: barRoot.label; elide: Text.ElideRight; style: Text.Outline; styleColor: root.withAlpha(root.bg, 0.7); font.pixelSize: 11; font.bold: true }
			QsText { id: bRightTxt; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } text: barRoot.rightText; style: Text.Outline; styleColor: root.withAlpha(root.bg, 0.7); font.pixelSize: 11; font.bold: true }
			MouseArea {
				id: bSliderMouse; anchors.fill: parent; enabled: barRoot.interactive; hoverEnabled: enabled; acceptedButtons: Qt.LeftButton | Qt.RightButton
				onPressed: mouse => barRoot.barPressed(mouse.button, mouse.x / width)
				onPositionChanged: mouse => { if (pressed && (mouse.buttons & Qt.LeftButton)) barRoot.barMoved(mouse.x / width) }
			}
		}
	}

	component QsMediaControls: RowLayout {
		id: mcBtns
		property int btnSize: 24; property int playSize: 32; property int iconSize: 18; property int playIconSize: 16; property bool pillBg: true
		spacing: 22
		Repeater {
			model: ["prev", "play", "next"]
			Rectangle {
				required property string modelData
				property bool isPlay: modelData === "play"
				implicitWidth: isPlay ? mcBtns.playSize : mcBtns.btnSize; implicitHeight: implicitWidth; radius: 8
				color: mcBtnMouse.containsMouse ? root.color4 : ((isPlay && mcBtns.pillBg) ? root.subtleFillHover : "transparent")
				Behavior on color { ColorAnimation { duration: root.hoverMs } }
				QsText { anchors.centerIn: parent; text: modelData === "prev" ? "󰒮" : (modelData === "next" ? "󰒭" : (root.mediaPlaying ? "󰏤" : "󰐊")); color: mcBtnMouse.containsMouse ? root.bg : ((!mcBtns.pillBg && parent.isPlay) ? root.color4 : root.fg); font.pixelSize: parent.isPlay ? mcBtns.playIconSize : mcBtns.iconSize; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
				MouseArea { id: mcBtnMouse; anchors.fill: parent; hoverEnabled: true; onClicked: root.mediaAction(modelData) }
			}
		}
	}

	component QsWallMedia: Item {
		id: wmRoot
		property bool activeVideo: false; property bool activeGif: false; property string mediaPath: ""
		function sync() { if (activeVideo && mediaPath !== "") vPlayer.play(); else vPlayer.stop() }
		onActiveVideoChanged: sync()
		Component.onCompleted: sync()
		AnimatedImage { anchors.fill: parent; visible: wmRoot.activeGif; source: (wmRoot.activeGif && wmRoot.mediaPath !== "") ? ("file://" + wmRoot.mediaPath) : ""; playing: visible; fillMode: Image.PreserveAspectCrop; asynchronous: true; cache: false; smooth: true }
		MediaPlayer { id: vPlayer; source: (wmRoot.activeVideo && wmRoot.mediaPath !== "") ? ("file://" + wmRoot.mediaPath) : ""; loops: MediaPlayer.Infinite; videoOutput: vOut; onSourceChanged: wmRoot.sync() }
		VideoOutput { id: vOut; anchors.fill: parent; visible: wmRoot.activeVideo; fillMode: VideoOutput.PreserveAspectCrop }
	}

	component QsMetricCard: QsCard {
		id: mcRoot
		property string icon: ""; property string title: ""; property string sub: ""; property string valueText: ""
		property string timeLabel: "last 60 s"; property string unitSuffix: "%"
		property real minBound: 0; property real maxBound: 100; property bool autoScale: true
		property var history: []
		property real effMax: {
			if (!autoScale) return maxBound
			let mx = minBound + 10
			for (let i = 0; i < history.length; i++) if (history[i] > mx) mx = history[i]
			return mx <= 22 ? 25 : (mx <= 48 ? 50 : (mx <= 72 ? 75 : maxBound))
		}
		implicitHeight: 102
		onHistoryChanged: { if (visible) graphCanvas.requestPaint() }
		onVisibleChanged: { if (visible) graphCanvas.requestPaint() }
		ColumnLayout {
			anchors.fill: parent; anchors.margins: 8; spacing: 4
			RowLayout {
				Layout.fillWidth: true; spacing: 8
				QsIconBox { boxSize: 32; icon: mcRoot.icon; baseBg: root.withAlpha(mcRoot.accentCol, 0.2); baseFg: mcRoot.accentCol; accentCol: mcRoot.accentCol }
				ColumnLayout {
					Layout.fillWidth: true; spacing: 1
					QsText { text: mcRoot.title; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
					QsText { text: mcRoot.sub; color: root.color8; font.pixelSize: 10; Layout.fillWidth: true; elide: Text.ElideRight }
				}
				QsText { text: mcRoot.valueText; color: mcRoot.accentCol; font.pixelSize: 15; font.bold: true }
			}
			Item {
				Layout.fillWidth: true; Layout.fillHeight: true
				Canvas {
					id: graphCanvas; anchors.fill: parent
					onPaint: {
						var ctx = getContext("2d"); ctx.reset()
						var w = width, h = height, padL = 30, padR = 6, padT = 5, padB = 4, gw = w - padL - padR, gh = h - padT - padB
						if (gw <= 4 || gh <= 4) return
						ctx.strokeStyle = root.subtleFillHover.toString(); ctx.lineWidth = 1; ctx.setLineDash([3, 3]); ctx.beginPath()
						ctx.moveTo(padL, padT); ctx.lineTo(w - padR, padT); ctx.moveTo(padL, padT + gh * 0.5); ctx.lineTo(w - padR, padT + gh * 0.5); ctx.moveTo(padL, padT + gh); ctx.lineTo(w - padR, padT + gh)
						ctx.stroke(); ctx.setLineDash([])
						var raw = mcRoot.history
						if (!raw || raw.length === 0) return
						var pts = raw
						if (raw.length > 120) { pts = []; var st = (raw.length - 1) / 119.0; for (var s = 0; s < 120; s++) pts.push(raw[Math.round(s * st)]) }
						var lo = mcRoot.minBound, hi = Math.max(lo + 1, mcRoot.effMax), n = pts.length, coords = []
						for (var i = 0; i < n; i++) coords.push({ x: padL + (n > 1 ? (i / (n - 1)) * gw : gw), y: padT + gh * (1.0 - Math.max(0, Math.min(1, (pts[i] - lo) / (hi - lo)))) })
						if (coords.length === 1) coords.unshift({ x: padL, y: coords[0].y })
						ctx.beginPath(); ctx.moveTo(coords[0].x, coords[0].y)
						for (var j = 0; j < coords.length - 1; j++) ctx.quadraticCurveTo(coords[j].x, coords[j].y, (coords[j].x + coords[j + 1].x) * 0.5, (coords[j].y + coords[j + 1].y) * 0.5)
						var last = coords[coords.length - 1]; ctx.lineTo(last.x, last.y)
						ctx.lineWidth = 2.0; ctx.strokeStyle = mcRoot.accentCol.toString(); ctx.stroke()
						ctx.lineTo(last.x, padT + gh); ctx.lineTo(coords[0].x, padT + gh); ctx.closePath()
						var grad = ctx.createLinearGradient(0, padT, 0, padT + gh)
						grad.addColorStop(0, root.withAlpha(mcRoot.accentCol, 0.30).toString()); grad.addColorStop(1, root.withAlpha(mcRoot.accentCol, 0.01).toString())
						ctx.fillStyle = grad; ctx.fill()
						ctx.beginPath(); ctx.arc(last.x, last.y, 3.2, 0, Math.PI * 2); ctx.fillStyle = mcRoot.accentCol.toString(); ctx.fill()
					}
				}
				QsText { anchors { left: parent.left; top: parent.top } text: Math.round(mcRoot.effMax) + mcRoot.unitSuffix; color: root.color8; font.pixelSize: 9 }
				QsText { anchors { left: parent.left; bottom: parent.bottom } text: Math.round(mcRoot.minBound) + mcRoot.unitSuffix; color: root.color8; font.pixelSize: 9 }
				QsText { anchors { right: parent.right; rightMargin: 6; top: parent.top } text: mcRoot.timeLabel; color: root.color8; font.pixelSize: 9 }
			}
		}
	}

	// === ENVIRONMENT, THEME & RUNTIME STATE ===
	readonly property var subPollTabs: ["net", "bt", "sound", "mic", "display"]
	property string homeDir: Quickshell.env("HOME")
	property string currentSessionUser: (Quickshell.env("USER") || Quickshell.env("LOGNAME") || "user").toLowerCase()
	property string niriSocket: Quickshell.env("NIRI_SOCKET")
	property string hyprSig: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
	property bool isVM: Quickshell.env("QSG_RENDER_LOOP") === "basic"
	property bool isHyprland: Quickshell.env("XDG_CURRENT_DESKTOP") === "Hyprland"
	property bool isInitialLogin: Quickshell.env("QS_START_LOCKED") === "1"
	property string backlightDir: ""; property int backlightMax: 100
	property bool hasBacklight: backlightDir !== ""
	property bool blurActive: cfgEnableBlur && !isVM
	property bool animActive: cfgEnableAnimations
	property int animMs: animActive ? cfgIslandAnimMs : 0
	property int closeMs: animActive ? cfgIslandCloseMs : 0
	property int hoverMs: animActive ? 130 : 0
	property int subAnimMs: (animActive && cfgSubmenuAnimStyle !== "none") ? cfgSubmenuAnimMs : 0
	property int subCloseMs: Math.round(subAnimMs * 0.75)
	property real panelAlpha: blurActive ? cfgGlassOpacity : cfgSolidOpacity

	property string wallpaperPath: ""; property string wallpaperFrame: ""; property string wallpaperSilhouette: ""
	property string prevWallSource: ""; property string liveMediaPath: ""
	property bool liveMediaIsVideo: false; property bool liveMediaIsGif: false; property bool prevWasLive: false
	property bool wallSwitching: false; property bool wallTransitionActive: false
	property bool animWallpapers: false; property bool firstRunDone: false
	property bool isVideoFile: isVideoPath(wallpaperPath)
	property bool isAnimatedGif: !isVideoFile && (wallpaperPath.toLowerCase().endsWith(".gif") || (animWallpapers && wallpaperPath.toLowerCase().endsWith(".webp")))
	property string staticWallSource: wallpaperPath === "" ? "" : (isVideoFile ? (wallpaperFrame !== "" ? ("file://" + wallpaperFrame) : "") : ("file://" + wallpaperPath))
	property bool hasActiveFullWindow: false; property bool isMonitorDpmsOff: false
	property bool shouldPlayAnimation: animWallpapers && (isVideoFile || isAnimatedGif) && !screenLocked && !(cfgPauseOnScreenOff && isMonitorDpmsOff) && !(cfgPauseOnFullscreen && hasActiveFullWindow)
	property string wallpaperLabel: { if (wallpaperPath === "") return "None"; let p = wallpaperPath.split("/"); return p.length >= 2 ? (p[p.length - 2] + " / " + p[p.length - 1]) : wallpaperPath }

	property color bg: "#1e1e2e"; property color fg: "#cdd6f4"; property color color0: "#282a36"
	property color color1: "#f38ba8"; property color color2: "#a6e3a1"; property color color3: "#f9e2af"
	property color color4: "#89b4fa"; property color color5: "#cba6f7"; property color color6: "#94e2d5"; property color color8: "#585b70"
	property bool isLightTheme: (0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b) > 0.5
	property color subtleFill: isLightTheme ? Qt.rgba(0, 0, 0, 0.07) : Qt.rgba(1, 1, 1, 0.08)
	property color subtleFillHover: isLightTheme ? Qt.rgba(0, 0, 0, 0.13) : Qt.rgba(1, 1, 1, 0.14)
	property color cardHoverCol: isLightTheme ? Qt.darker(color0, 1.06) : Qt.lighter(color0, 1.12)
	property color cardBg: blurActive ? withAlpha(color0, 0.38) : color0
	property color cardHoverBg: blurActive ? withAlpha(isLightTheme ? Qt.darker(color0, 1.08) : Qt.lighter(color0, 1.24), 0.58) : cardHoverCol
	property color cardActiveBg: blurActive ? withAlpha(color4, 0.24) : Qt.tint(color0, withAlpha(color4, 0.20))
	property color cardActiveHoverBg: blurActive ? withAlpha(color4, 0.34) : Qt.tint(cardHoverCol, withAlpha(color4, 0.26))
	property color cardBorderCol: blurActive ? withAlpha(fg, isLightTheme ? 0.12 : 0.09) : withAlpha(fg, isLightTheme ? 0.09 : 0.06)

	property bool barVisible: true; property var activeScreen: null; property bool hoverPreviewActive: false
	property string centerMode: "none"; property string sysSubmenu: ""; property string calSubmenu: ""
	property bool screenLocked: isInitialLogin; property bool wsExpanded: false
	property int lastActiveWs: 1; property string lastWsSignature: ""
	property var niriWorkspaces: []; property var niriWindows: []; property bool niriStreamSynced: false
	property real mediaProg: 0.0; property bool mediaCardOpen: false; property var overviewWindows: []
	property string searchQuery: ""; property int selectedAppIndex: 0; property bool keepLauncherModel: false
	property var filteredApps: {
		if (centerMode !== "launcher" && !keepLauncherModel) return []
		let all = DesktopEntries.applications.values, q = searchQuery.toLowerCase().trim(), res = []
		for (let i = 0; i < all.length; i++) {
			let a = all[i]
			if (!a.noDisplay && (q === "" || (a.name && a.name.toLowerCase().includes(q)) || (a.genericName && a.genericName.toLowerCase().includes(q)) || (a.comment && a.comment.toLowerCase().includes(q)))) res.push(a)
		}
		return res
	}

	SystemClock { id: sysClock; precision: SystemClock.Minutes }
	property string timeStr: Qt.formatDateTime(sysClock.date, "HH:mm")
	property string dateStr: Qt.formatDateTime(sysClock.date, "dd MMM")
	property string lockDateFormatted: Qt.formatDateTime(sysClock.date, "dddd, MMMM d").toUpperCase()
	property string weatherShort: "󰖕 --°C"; property bool weatherLoading: false; property string weatherFullLoc: "Local Weather"
	property var weatherCurrent: ({ "icon": "󰖕", "cond": "Fetching...", "temp": "--°C", "feels": "--°C", "wind": "-- km/h", "hum": "--%", "precip": "0.0 mm • UV 0", "press": "1013 hPa" })
	property var weatherDays: ({})
	property bool weatherLocPrompt: false; property string weatherSavedLoc: ""; property int weatherReqSeq: 0; property bool eventInputActive: false
	property bool hasTextPrompt: wifiPromptSsid !== "" || weatherLocPrompt || eventInputActive
	property string todayIso: Qt.formatDate(sysClock.date, "yyyy-MM-dd")
	property int calMonth: (new Date()).getMonth(); property int calYear: (new Date()).getFullYear(); property var calendarDays: []
	property string hoveredDateIso: ""; property string selectedDateIso: todayIso; property var calEvents: ({})

	property bool audioReady: false; property string osdMode: "volume"
	property int brightnessPct: 100; property int lastBrightnessPct: -1; property int lastSentBright: -1
	property var sinkAudio: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
	property var sourceAudio: Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.audio : null
	property int outVolPct: sinkAudio ? Math.round(sinkAudio.volume * 100) : 45
	property bool outMuted: sinkAudio ? sinkAudio.muted : false
	property int micVolPct: sourceAudio ? Math.round(sourceAudio.volume * 100) : 100
	property bool micMuted: sourceAudio ? sourceAudio.muted : false
	property bool isHeadphones: matchAudioDev(Pipewire.defaultAudioSink, /headphone|headset|bluez|earphone|buds/)
	property bool isHeadsetMic: matchAudioDev(Pipewire.defaultAudioSource, /headset|bluez|buds|headphone/)

	property string ethIface: ""; property bool ethConnected: false; property string ethIp: "Disconnected"
	property bool hasWifiHw: false; property bool wifiEnabled: true; property string netName: "Offline"
	property var netList: []; property var savedWifiList: []; property string wifiPromptSsid: ""
	property bool hasBtAdapter: false; property bool btEnabled: false; property string btName: "No Adapter"
	property var btList: []; property var pairedBtList: []; property bool showSavedList: false; property string expandedDevInfo: ""; property string btBusyMac: ""
	property var audioSinks: []; property var audioSources: []
	property var monitorsList: []; property string lastDispRaw: ""; property string expandedResMon: ""
	property bool wallSurfaceReady: true; property bool wallJustRemapped: false
	property bool nightLightOn: false; property int nightLightTemp: 4000

	property bool hasBattery: UPower.displayDevice ? UPower.displayDevice.isLaptopBattery : false
	property bool canHibernate: false
	property int batPct: (UPower.displayDevice && UPower.displayDevice.isLaptopBattery) ? Math.round(UPower.displayDevice.percentage * 100) : 100
	property bool batCharging: UPower.displayDevice && UPower.displayDevice.state === UPowerDeviceState.Charging
	property bool onBattery: hasBattery && (Boolean(UPower.onBattery) || (UPower.displayDevice !== null && (UPower.displayDevice.state === UPowerDeviceState.Discharging || UPower.displayDevice.state === UPowerDeviceState.PendingDischarge)))
	property string batHealth: "100%"; property string batPowerDraw: "0.0 W"; property string batCycles: "0"; property string batTech: "Li-ion"; property var batHistory: []
	property string batTimeLabel: { let m = Math.max(0, (batHistory.length - 1) * 2); if (m < 2) return "live"; if (m < 60) return "last " + m + " m"; let h = m / 60.0; return "last " + (h >= 10 ? Math.round(h) : h.toFixed(1)) + " h" }
	property bool pwrLoaded: false; property string expandedPwrMenu: ""
	property var pwrCfg: ({
		"bat": { "profile": "quiet", "screenOffMin": 5, "sleepAction": "suspend", "sleepMin": 10, "lid": "suspend" },
		"ac": { "profile": "balanced", "screenOffMin": 10, "sleepAction": "suspend", "sleepMin": 30, "lid": "suspend" }
	})

	property bool isRecording: false; property int recSeconds: 0; property bool recSysAudio: true; property bool recMicAudio: false; property bool recAreaSelect: false
	property string cpuModel: "Processor"; property string cpuThreads: "4 threads"; property string cpuLoad: "0.20"
	property int cpuUsage: 0; property int cpuTemp: 40; property string ramInfo: "0 / 0 GiB"; property string ramSlotsInfo: "System RAM"; property int ramPct: 0
	property var cpuHistory: []; property var tempHistory: []; property var ramHistory: []
	property string diskRootInfo: "0 / 0 GiB"; property int diskRootPct: 0; property string diskSecInfo: "Not mounted"
	property string kernelVer: "Linux"; property string uptimeStr: "0m"
	ListModel { id: workspacesModel }
	property bool wsPillHovered: false
	property var popupNotifications: []

	property var usersList: [currentSessionUser]; property int selectedUserIdx: 0
	property string selectedUser: (usersList.length > 0 && selectedUserIdx >= 0 && selectedUserIdx < usersList.length) ? usersList[selectedUserIdx] : currentSessionUser
	property bool isSwitchingUser: selectedUser !== currentSessionUser
	property bool authError: false; property bool authBusy: false; property bool lockPromptActive: false; property string pendingPassword: ""
	property bool showLiveLockWall: animWallpapers && cfgLockKeepAnimated && (isVideoFile || isAnimatedGif)
	property string lockWeatherMain: weatherShort + (!weatherShort.includes("--") && weatherCurrent.cond ? ("   •   " + weatherCurrent.cond) : "")
	property string lockWeatherSub: weatherShort.includes("--") ? "" : ("Temp: " + weatherCurrent.temp + " (Feels " + weatherCurrent.feels + ")   •   󰖝 " + weatherCurrent.wind + "   •   󰖎 " + weatherCurrent.hum)
	property var activePlayer: {
		let list = Mpris.players.values
		if (!list || list.length === 0) return null
		for (let i = 0; i < list.length; i++) if (list[i].playbackState === MprisPlaybackState.Playing) return list[i]
		return list[0]
	}
	property bool mediaPlaying: activePlayer !== null && activePlayer.playbackState === MprisPlaybackState.Playing

	// === INTERNAL HELPERS ===
	function withAlpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
	function runCmd(cmd) { Quickshell.execDetached(["bash", "-c", cmd]) }
	function runAndPoll(cmd) { runCmd(cmd); deferPollTimer.restart() }
	function shQuote(s) { return "'" + String(s || "").replace(/'/g, "'\\''") + "'" }
	function writeConfigFile(relPath, content) {
		let dir = homeDir + "/.config/quickshell", f = dir + "/" + relPath
		if (content === "") runCmd("mkdir -p " + shQuote(dir) + " && : > " + shQuote(f))
		else runCmd("mkdir -p " + shQuote(dir) + " && printf '%s' " + shQuote(content) + " > " + shQuote(f + ".tmp") + " && mv -f " + shQuote(f + ".tmp") + " " + shQuote(f))
	}
	function isVideoPath(p) { let s = String(p || "").toLowerCase(); return s.endsWith(".webm") || s.endsWith(".mp4") }
	function matchAudioDev(d, re) { return d ? re.test(((d.name || "") + " " + (d.description || "") + " " + (d.nickname || "")).toLowerCase()) : false }
	function calcMaxTex(scr, dpr, blur) { return blur ? 640 : Math.max(1920, Math.round(Math.max(scr.width, scr.height) * Math.max(1, dpr))) }
	function fmtMode(m) { return String(m || "").replace("@", " @ ").replace(/(\.\d*?[1-9])0+$/, "$1").replace(/\.0+$/, "") + " Hz" }
	function pushHist(arr, val, maxLen) { let a = arr ? arr.slice() : []; a.push(val); if (a.length > (maxLen || 30)) a.shift(); return a }
	function parseList(raw, minCols, fn) {
		let r = raw.split(";"), a = []
		for (let i = 0; i < r.length; i++) { let f = r[i].split("^"); if (f.length >= minCols && f[0] !== "") { let item = fn(f); if (item !== null) a.push(item) } }
		return a
	}
	function formatSec(s) { let sec = Math.max(0, Math.floor(s || 0)), m = Math.floor(sec / 60), r = sec % 60; return m + ":" + (r < 10 ? "0" + r : r) }
	function saveJsonBool(key, val, extraCmd) {
		let f = homeDir + "/.config/quickshell/colors.json", b = val ? "true" : "false"
		let upd = "f=" + shQuote(f) + "; if [ -f \"$f\" ] && command -v jq >/dev/null 2>&1; then jq --arg k " + shQuote(key) + " --argjson v " + b + " '.[$k]=$v' \"$f\" > \"$f.tmp\" && mv -f \"$f.tmp\" \"$f\"; else sed -i 's/\"" + key + "\": *[a-z]*/\"" + key + "\": " + b + "/' \"$f\" 2>/dev/null || true; fi"
		runCmd((extraCmd || "") + upd)
	}
	function pwrProfileLabel(p) { return ({ "quiet": "Quiet", "performance": "Performance" })[p] || "Balanced" }
	function pwrMinLabel(m) { return (!m || m <= 0) ? "Never" : (m + " min") }
	function pwrActionLabel(a, compact) {
		return ({ "suspend": "Suspend", "hibernate": "Hibernate", "suspend-then-hibernate": compact ? "Susp→Hib" : "Suspend → Hib", "lock": "Lock", "ignore": "Ignore" })[a] || "Never"
	}
	function pwrSleepSummary(c) { return (!c || c.sleepAction === "none" || !c.sleepMin || c.sleepMin <= 0) ? "Never" : (pwrActionLabel(c.sleepAction, true) + " • " + c.sleepMin + "m") }
	function applySystemPower() {
		let b = pwrCfg.bat, a = pwrCfg.ac
		runCmd("sudo -n /usr/bin/qs-session --power " + b.profile + " " + a.profile + " " + (hasBattery ? b.lid : "none") + " " + (hasBattery ? a.lid : "none") + " >/dev/null 2>&1")
	}
	function applyIdleProfile() {
		let c = onBattery ? pwrCfg.bat : pwrCfg.ac
		runCmd("/usr/bin/qs-session --idle " + c.screenOffMin + " " + c.sleepAction + " " + c.sleepMin + " >/dev/null 2>&1")
	}
	function updatePowerSetting(src, key, val, doSys, doIdle) {
		let copy = { "bat": Object.assign({}, pwrCfg.bat), "ac": Object.assign({}, pwrCfg.ac) }
		copy[src][key] = val
		if (key === "sleepAction" && val !== "none" && (!copy[src].sleepMin || copy[src].sleepMin <= 0)) copy[src].sleepMin = (src === "bat" ? 10 : 30)
		pwrCfg = copy; pwrLoaded = true
		writeConfigFile("power.json", JSON.stringify(copy, null, "\t") + "\n")
		if (doSys) applySystemPower()
		if (doIdle && ((src === "bat" && onBattery) || (src === "ac" && !onBattery))) applyIdleProfile()
	}
	function applyWorkspaceState(list, cur) {
		if (!list || list.length === 0) return
		list.sort((a, b) => a.idx - b.idx)
		let sig = list.map(w => w.idx + ":" + (w.active ? "1" : "0") + ":" + (w.occupied ? "1" : "0")).join(" ")
		if (sig === lastWsSignature && workspacesModel.count === list.length) { lastActiveWs = cur; return }
		for (let i = 0; i < list.length; i++) {
			let w = list[i]
			if (i < workspacesModel.count) {
				if (workspacesModel.get(i).idx !== w.idx) workspacesModel.setProperty(i, "idx", w.idx)
				if (workspacesModel.get(i).active !== w.active) workspacesModel.setProperty(i, "active", w.active)
				if (workspacesModel.get(i).occupied !== w.occupied) workspacesModel.setProperty(i, "occupied", w.occupied)
			} else workspacesModel.append(w)
		}
		while (workspacesModel.count > list.length) workspacesModel.remove(workspacesModel.count - 1)
		if (lastWsSignature !== "" && sig !== lastWsSignature) { lastActiveWs = cur; wsExpanded = true; wsCollapseTimer.restart() }
		else lastActiveWs = cur
		lastWsSignature = sig
	}
	function syncNiriWorkspaces() {
		if (!niriWorkspaces || niriWorkspaces.length === 0) return
		let out = ""
		for (let i = 0; i < niriWorkspaces.length; i++) if (niriWorkspaces[i].is_focused) { out = niriWorkspaces[i].output || ""; break }
		if (out === "") for (let i = 0; i < niriWorkspaces.length; i++) if (niriWorkspaces[i].is_active) { out = niriWorkspaces[i].output || ""; break }
		if (out === "") out = niriWorkspaces[0].output || ""
		let list = [], cur = lastActiveWs
		for (let i = 0; i < niriWorkspaces.length; i++) {
			let w = niriWorkspaces[i]
			if ((w.output || "") !== out) continue
			let act = Boolean(w.is_active)
			if (act) cur = w.idx
			list.push({ "idx": w.idx, "active": act, "occupied": (w.active_window_id !== null && w.active_window_id !== undefined) || act })
		}
		applyWorkspaceState(list, cur)
	}
	function syncNiriWindows() {
		let wsMap = {}
		for (let i = 0; i < niriWorkspaces.length; i++) wsMap[niriWorkspaces[i].id] = niriWorkspaces[i].idx
		let out = []
		for (let i = 0; i < niriWindows.length; i++) {
			let w = niriWindows[i]
			if (w.id === null || w.id === undefined) continue
			let wsIdx = (w.workspace_id !== null && w.workspace_id !== undefined && wsMap[w.workspace_id] !== undefined) ? wsMap[w.workspace_id] : (w.workspace_id || "")
			out.push({ "ws": String(wsIdx), "app": String(w.app_id || ""), "title": String(w.title || ""), "id": String(w.id) })
		}
		overviewWindows = out
	}
	function runDpmsFsPoll(withDpms, withFs) {
		if (dpmsFsPoll.running) return
		dpmsFsPoll.checkDpms = Boolean(withDpms)
		dpmsFsPoll.checkFs = Boolean(withFs)
		dpmsFsPoll.running = true
	}
	function pad2(n) { return n < 10 ? ("0" + n) : String(n) }
	function isoFromDate(dt) { return dt.getFullYear() + "-" + pad2(dt.getMonth() + 1) + "-" + pad2(dt.getDate()) }
	function dateFromIso(iso) { let p = String(iso || "").split("-"); return p.length === 3 ? new Date(parseInt(p[0]), parseInt(p[1]) - 1, parseInt(p[2])) : new Date() }
	function fmtLongDate(iso) { return Qt.formatDate(dateFromIso(iso), "dd MMMM yyyy") }
	function updateCalendar() {
		let startDow = (new Date(calYear, calMonth, 1).getDay() + 6) % 7, days = new Date(calYear, calMonth + 1, 0).getDate(), arr = []
		for (let i = 0; i < startDow; i++) arr.push({ "day": "", "iso": "", "today": false })
		for (let d = 1; d <= days; d++) {
			let iso = calYear + "-" + pad2(calMonth + 1) + "-" + pad2(d)
			arr.push({ "day": d.toString(), "iso": iso, "today": iso === todayIso })
		}
		calendarDays = arr
	}
	function shiftMonth(delta) {
		let dt = new Date(calYear, calMonth + delta, 1)
		calMonth = dt.getMonth(); calYear = dt.getFullYear(); hoveredDateIso = ""; updateCalendar()
	}
	function openDayView(iso) {
		if (!iso) return
		let dt = dateFromIso(iso)
		selectedDateIso = iso; calMonth = dt.getMonth(); calYear = dt.getFullYear(); hoveredDateIso = ""
		weatherLocPrompt = false; eventInputActive = false; calSubmenu = "day"; updateCalendar()
	}
	function shiftSelectedDay(delta) { let dt = dateFromIso(selectedDateIso); dt.setDate(dt.getDate() + delta); openDayView(isoFromDate(dt)) }
	function dayWeatherBadge(iso, days) {
		if (!iso || iso === todayIso) return weatherShort
		let d = (days || weatherDays)[iso]
		return d ? (d.icon + " " + d.max) : "󰖕 --"
	}
	function upcomingDays(iso, days) {
		let base = dateFromIso(iso), src = days || weatherDays, res = []
		for (let i = 1; i <= 6; i++) {
			let dt = new Date(base.getFullYear(), base.getMonth(), base.getDate() + i), k = isoFromDate(dt), d = src[k]
			if (d) res.push({ "iso": k, "label": Qt.formatDate(dt, "ddd dd"), "icon": d.icon, "max": d.max, "min": d.min })
		}
		return res
	}
	function saveCalEvents() { writeConfigFile("events.json", JSON.stringify(calEvents)) }
	function addCalEvent(iso, txt) {
		let t = String(txt || "").trim(); if (!iso || t === "") return
		let copy = Object.assign({}, calEvents), arr = copy[iso] ? copy[iso].slice() : []
		arr.push(t); copy[iso] = arr; calEvents = copy; saveCalEvents()
	}
	function removeCalEvent(iso, idx) {
		if (!iso || !calEvents[iso]) return
		let copy = Object.assign({}, calEvents), arr = copy[iso].slice()
		arr.splice(idx, 1); if (arr.length > 0) copy[iso] = arr; else delete copy[iso]
		calEvents = copy; saveCalEvents()
	}
	function syncMediaProg() { if (activePlayer) mediaProg = (activePlayer.length > 0) ? Math.min(1, Math.max(0, activePlayer.position / activePlayer.length)) : 0.25 }
	function scheduleWallRefresh() { wallRemapCooldown.stop(); wallRemapDelay.restart() }
	function clearSubState() { wifiPromptSsid = ""; weatherLocPrompt = false; eventInputActive = false; hoveredDateIso = ""; expandedResMon = ""; showSavedList = false; expandedDevInfo = ""; expandedPwrMenu = "" }
	function requestSubPoll(sub) {
		if (!sub) return
		if (subPoll.running) { if (subPoll.activeSub !== sub) subPoll.queuedSub = sub }
		else { subPoll.queuedSub = ""; subPoll.activeSub = sub; subPoll.running = true }
	}
	function pollCurrentView() {
		if (centerMode === "overview") {
			if (niriSocket !== "" && niriStreamSynced) syncNiriWindows()
			else overviewPoll.running = true
		} else if (centerMode === "system") {
			if (sysSubmenu === "") sysPoll.running = true
			else if (sysSubmenu === "cpu") { statPoll.running = true; diskPoll.running = true }
			else if (sysSubmenu === "battery") { if (hasBattery && batHistory.length === 0) batHistory = [batPct]; if (hasBattery) batPoll.running = true }
			else if (subPollTabs.indexOf(sysSubmenu) >= 0) requestSubPoll(sysSubmenu)
		}
	}
	function setPanel(mode, toggle) {
		if (toggle && centerMode === mode) mode = "none"
		autoCloseTimer.stop(); clearSubState()
		if (mode !== "none") {
			hoverPreviewActive = false; sysSubmenu = ""; calSubmenu = ""
			if (mode === "launcher") { searchQuery = ""; selectedAppIndex = 0 }
			else if (mode === "calendar") { let d = new Date(); calMonth = d.getMonth(); calYear = d.getFullYear(); selectedDateIso = todayIso; updateCalendar() }
		}
		centerMode = mode
		if (mode === "overview") pollCurrentView()
		else if (mode === "system") { sysPoll.running = true }
	}
	function openSubmenu(sub) { clearSubState(); sysSubmenu = sub; if (sub !== "") pollCurrentView() }
	function triggerOsd(mode) { if (!audioReady && mode !== "brightness") return; osdMode = mode; osdTimer.restart() }
	function triggerLock() { setPanel("none"); let idx = usersList.indexOf(currentSessionUser); if (idx >= 0) selectedUserIdx = idx; runCmd("touch \"${XDG_RUNTIME_DIR:-/run/user/$UID}/qs_lock_active\" 2>/dev/null || true"); screenLocked = true }

	function execPower(action) {
		if (action === "lock") { triggerLock(); return }
		if (action === "logout") { cleanExitSession(""); return }
		if (action === "suspend" || action === "hibernate") { isMonitorDpmsOff = true; triggerLock() }
		const cmds = {
			"poweroff": "loginctl poweroff 2>/dev/null || sudo -n poweroff 2>/dev/null || poweroff",
			"reboot": "loginctl reboot 2>/dev/null || sudo -n reboot 2>/dev/null || reboot",
			"suspend": "/usr/bin/qs-session --suspend",
			"hibernate": "sleep 0.3; loginctl hibernate 2>/dev/null || sudo -n ZZZ 2>/dev/null || ZZZ"
		}
		if (cmds[action]) runCmd(cmds[action])
	}
	function cleanExitSession(targetUser) {
		let sw = "rm -f \"${XDG_RUNTIME_DIR:-/run/user/$UID}/qs_lock_active\" 2>/dev/null || true; " + (targetUser !== "" ? ("sudo -n /usr/bin/qs-session --switch " + shQuote(targetUser) + " 2>/dev/null || true; ") : "")
		let clean = "pkill -u \"$UID\" -f '[t]heming --daemon|[q]s-session --clipboard' 2>/dev/null || true; pkill -u \"$UID\" -x 'hypridle|wlsunset|wf-recorder' 2>/dev/null || true; [ -d /run/systemd/system ] || pkill -u \"$UID\" -x 'wireplumber|pipewire-pulse|pipewire' 2>/dev/null || true; "
		runCmd(sw + clean + "niri msg action quit -s 2>/dev/null || hyprctl dispatch exit 2>/dev/null || loginctl terminate-session $XDG_SESSION_ID 2>/dev/null || pkill -TERM -u \"$UID\" -x 'niri|Hyprland'")
	}
	function launchApp(a) {
		if (!a) return
		setPanel("none")
		if (a.runInTerminal) {
			let cmd = (a.command && a.command.length > 0) ? ["kitty", "-e"].concat(a.command) : ["kitty", "-e", a.execString.replace(/%[fFuUdDnNickvm]/g, "").trim()]
			Quickshell.execDetached({ command: cmd, workingDirectory: a.workingDirectory || homeDir })
		} else a.execute()
	}
	function focusWorkspace(idx) { lastActiveWs = idx; runCmd((isHyprland ? "hyprctl dispatch workspace " : "niri msg action focus-workspace ") + idx) }
	function mediaAction(act) { if (!activePlayer) return; if (act === "prev") activePlayer.previous(); else if (act === "next") activePlayer.next(); else activePlayer.togglePlaying() }
	function activateTrayItem(item, win, w, btn) {
		try {
			let pos = w ? w.mapToItem(null, 0, w.height) : Qt.point(200, 48)
			if (btn === Qt.RightButton) { if (item.hasMenu) item.display(win, pos.x, pos.y); else item.secondaryActivate() }
			else { if (item.onlyMenu && item.hasMenu) item.display(win, pos.x, pos.y); else item.activate() }
		} catch (e) {}
	}
	function cycleUser(step) { if (usersList.length <= 1) return; let n = usersList.length; selectedUserIdx = (selectedUserIdx + (step % n) + n) % n; authError = false; lockPromptActive = true }
	function checkFirstRunNiri() { if (!firstRunDone && !isHyprland && !screenLocked) { firstRunDone = true; saveJsonBool("firstRunDone", true, "sleep 0.6 && niri msg action show-hotkey-overlay >/dev/null 2>&1 & ") } }
	function httpGetJson(url, cb) {
		try {
			let xhr = new XMLHttpRequest()
			xhr.open("GET", url)
			xhr.onreadystatechange = function() {
				if (xhr.readyState !== XMLHttpRequest.DONE) return
				if (xhr.status >= 200 && xhr.status < 300) { try { cb(JSON.parse(xhr.responseText)) } catch (e) { cb(null) } }
				else cb(null)
			}
			xhr.send()
		} catch (e) { cb(null) }
	}
	function wInfo(code) {
		const m = { 0: ["Clear", "󰖙"], 1: ["Mainly clear", "󰖕"], 2: ["Partly cloudy", "󰖕"], 3: ["Overcast", "󰖐"], 45: ["Fog", "󰖑"], 48: ["Fog", "󰖑"], 51: ["Drizzle", "󰖗"], 53: ["Drizzle", "󰖗"], 55: ["Drizzle", "󰖗"], 61: ["Rain", "󰖗"], 63: ["Rain", "󰖗"], 65: ["Rain", "󰖗"], 80: ["Rain", "󰖗"], 81: ["Rain", "󰖗"], 82: ["Rain", "󰖗"], 71: ["Snow", "󰖘"], 73: ["Snow", "󰖘"], 75: ["Snow", "󰖘"], 77: ["Snow", "󰖘"], 85: ["Snow", "󰖘"], 86: ["Snow", "󰖘"], 95: ["Thunderstorm", "󰖓"], 96: ["Thunderstorm", "󰖓"], 99: ["Thunderstorm", "󰖓"] }
		return m[parseInt(code) || 0] || ["Cloudy", "󰖕"]
	}
	function fmtTemp(v) { if (v === null || v === undefined || isNaN(Number(v))) return "--"; let n = Math.round(Number(v)); return (n > 0 ? "+" : "") + n + "°C" }
	function saveWeatherLoc(val) { weatherSavedLoc = val; writeConfigFile("weather.loc", val) }
	function fetchWeather(cmd) {
		let seq = ++weatherReqSeq, c = String(cmd || "")
		weatherTimeout.restart()
		function finish() { if (seq === weatherReqSeq) { weatherLoading = false; weatherTimeout.stop() } }
		function loadForecast(lat, lon, locParts) {
			if (seq !== weatherReqSeq) return
			let dedup = []
			for (let i = 0; i < locParts.length; i++) if (locParts[i] && dedup.indexOf(String(locParts[i])) < 0) dedup.push(String(locParts[i]))
			let fullLoc = dedup.length > 0 ? dedup.join(", ") : "Local Area"
			let url = "https://api.open-meteo.com/v1/forecast?latitude=" + lat + "&longitude=" + lon + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,surface_pressure,wind_speed_10m&daily=weather_code,temperature_2m_max,temperature_2m_min,apparent_temperature_max,apparent_temperature_min,precipitation_sum,precipitation_probability_max,wind_speed_10m_max,uv_index_max,sunrise,sunset&timezone=auto&forecast_days=14"
			httpGetJson(url, function(w) {
				if (seq !== weatherReqSeq) return
				if (!w || !w.current || !w.daily) { finish(); return }
				let cur = w.current, dl = w.daily, ci = wInfo(cur.weather_code)
				let tS = fmtTemp(cur.temperature_2m), fS = fmtTemp(cur.apparent_temperature)
				let wind = Math.round(Number(cur.wind_speed_10m || 0)) + " km/h", hum = Math.round(Number(cur.relative_humidity_2m || 0)) + "%"
				let precipV = Number(cur.precipitation || 0).toFixed(1) + " mm", uvs = dl.uv_index_max || [], uv0 = String(Math.round(Number(uvs[0] || 0)))
				let press = Math.round(Number(cur.surface_pressure || 1013)) + " hPa"
				let days = {}, dts = dl.time || [], wcs = dl.weather_code || [], tmaxs = dl.temperature_2m_max || [], tmins = dl.temperature_2m_min || []
				let fmaxs = dl.apparent_temperature_max || [], fmins = dl.apparent_temperature_min || [], psums = dl.precipitation_sum || []
				let pprobs = dl.precipitation_probability_max || [], wmaxs = dl.wind_speed_10m_max || [], srs = dl.sunrise || [], sss = dl.sunset || []
				for (let i = 0; i < dts.length; i++) {
					let iso = dts[i], di = wInfo(wcs[i]), ppr = pprobs[i], wm = wmaxs[i], duv = uvs[i]
					days[iso] = {
						"iso": iso, "icon": di[1], "cond": di[0], "max": fmtTemp(tmaxs[i]), "min": fmtTemp(tmins[i]),
						"fmax": fmtTemp(fmaxs[i]), "fmin": fmtTemp(fmins[i]),
						"wind": (wm !== null && wm !== undefined) ? (Math.round(Number(wm)) + " km/h") : "--",
						"rain": Number(psums[i] || 0).toFixed(1) + " mm" + ((ppr !== null && ppr !== undefined) ? (" • " + Math.round(Number(ppr)) + "%") : ""),
						"uv": (duv !== null && duv !== undefined) ? ("UV " + Math.round(Number(duv))) : "UV --",
						"sun": (String(srs[i] || "").slice(-5) || "--:--") + " / " + (String(sss[i] || "").slice(-5) || "--:--")
					}
				}
				root.weatherShort = ci[1] + " " + tS; root.weatherFullLoc = fullLoc
				root.weatherCurrent = { "icon": ci[1], "cond": ci[0], "temp": tS, "feels": fS, "wind": wind, "hum": hum, "precip": precipV + " • UV " + uv0, "press": press }
				root.weatherDays = days; finish()
			})
		}
		function fetchByIp(idx) {
			if (seq !== weatherReqSeq) return
			let urls = ["https://get.geojs.io/v1/ip/geo.json", "https://ipwho.is/"]
			if (idx >= urls.length) { finish(); return }
			httpGetJson(urls[idx], function(g) {
				if (seq !== weatherReqSeq) return
				if (g && g.latitude !== null && g.latitude !== undefined && g.longitude !== null && g.longitude !== undefined) loadForecast(g.latitude, g.longitude, [g.city, g.region, g.country])
				else fetchByIp(idx + 1)
			})
		}
		function geocode(name, onFound, onMiss) {
			let qs = name.indexOf(",") >= 0 ? [name, name.split(",")[0].trim()] : [name]
			function step(i) {
				if (seq !== weatherReqSeq) return
				if (i >= qs.length || !qs[i]) { onMiss(); return }
				httpGetJson("https://geocoding-api.open-meteo.com/v1/search?name=" + encodeURIComponent(qs[i]) + "&count=1&format=json", function(res) {
					if (seq !== weatherReqSeq) return
					let r = (res && res.results && res.results.length > 0) ? res.results[0] : null
					if (r && r.latitude !== undefined && r.longitude !== undefined) onFound(r.latitude, r.longitude, [r.name, r.admin1, r.country])
					else step(i + 1)
				})
			}
			step(0)
		}
		let saved = weatherSavedLoc.trim()
		if (c === "AUTO") { saveWeatherLoc(""); fetchByIp(0) }
		else if (c.startsWith("SET:")) {
			let custom = c.substring(4).trim()
			geocode(custom, function(lat, lon, parts) { saveWeatherLoc(custom); loadForecast(lat, lon, parts) }, function() {
				if (saved !== "" && saved !== custom) geocode(saved, loadForecast, function() { fetchByIp(0) })
				else fetchByIp(0)
			})
		} else if (saved !== "") geocode(saved, loadForecast, function() { fetchByIp(0) })
		else fetchByIp(0)
	}
	function applyWeatherLoc(val) {
		let v = String(val || "").trim(); weatherLocPrompt = false; weatherLoading = true
		fetchWeather((v === "" || v.toLowerCase() === "auto") ? "AUTO" : ("SET:" + v))
	}
	function setBrightness(pct, showOsd) { let p = Math.max(5, Math.min(100, Math.round(pct))); if (p === brightnessPct) return; brightnessPct = p; if (showOsd) triggerOsd("brightness"); brightApplyTimer.restart() }
	function setAudioVol(isMic, pct) {
		let p = Math.max(0, Math.min(100, Math.round(pct))), a = isMic ? sourceAudio : sinkAudio
		if (a) a.volume = p / 100.0
		else { if (isMic) micVolPct = p; else outVolPct = p; runCmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_" + (isMic ? "SOURCE" : "SINK") + "@ " + p + "%") }
	}
	function toggleAudioMute(isMic) {
		let a = isMic ? sourceAudio : sinkAudio
		if (a) a.muted = !a.muted
		else { if (isMic) micMuted = !micMuted; else outMuted = !outMuted; runCmd("wpctl set-mute @DEFAULT_AUDIO_" + (isMic ? "SOURCE" : "SINK") + "@ toggle") }
	}
	function setMonitor(mon, mode, scale) {
		if (!mon || !mon.name) return
		lastDispRaw = ""
		runAndPoll(isHyprland ? ("hyprctl keyword monitor " + mon.name + "," + (mode || mon.curMode) + ",auto," + (scale || mon.scale)) : ("niri msg output " + shQuote(mon.name) + (mode ? (" mode " + mode) : (" scale " + scale))))
		displayPollTimer.restart(); scheduleWallRefresh()
	}
	function syncLiveMedia() {
		let ok = animWallpapers && (isVideoFile || isAnimatedGif) && wallpaperPath !== ""
		liveMediaPath = ok ? wallpaperPath : ""; liveMediaIsVideo = ok && isVideoFile; liveMediaIsGif = ok && isAnimatedGif
	}
	function finishWallTransition() { if (!wallTransitionActive && !prevWasLive && prevWallSource === "") return; wallTransitionActive = false; prevWasLive = false; prevWallSource = ""; syncLiveMedia() }
	function toggleWallpaperMode() { if (wallSwitching) return; wallSwitching = true; wallSwitchTimeout.restart(); runCmd("theming " + (animWallpapers ? "static" : "animated")) }
	function toggleUiBlur() {
		if (isVM) return
		cfgEnableBlur = !cfgEnableBlur
		let extra = ""
		if (isHyprland) extra = "hyprctl keyword decoration:blur:enabled " + (cfgEnableBlur ? "true" : "false") + " >/dev/null 2>&1; "
		else {
			let b = cfgEnableBlur ? "true" : "false", s = cfgEnableBlur ? "off" : "on"
			extra = "f=" + shQuote(homeDir + "/.config/niri/config.kdl") + "; [ -f \"$f\" ] && sed -i -E -e 's|blur (true|false) // qs-blur|blur " + b + " // qs-blur|g' -e 's|(on|off) // qs-shadow|" + s + " // qs-shadow|g' \"$f\" 2>/dev/null; "
		}
		saveJsonBool("uiBlur", cfgEnableBlur, extra)
	}
	function toggleUiAnimations() { cfgEnableAnimations = !cfgEnableAnimations; saveJsonBool("uiAnimations", cfgEnableAnimations, "") }
	function toggleEthernet() { if (ethIface !== "") runAndPoll("nmcli dev " + (ethConnected ? "disconnect " : "connect ") + ethIface) }
	function toggleBluetooth() { if (hasBtAdapter) runAndPoll(btEnabled ? "bluetoothctl power off; rfkill block bluetooth" : "rfkill unblock bluetooth; bluetoothctl power on") }
	function toggleBtDevice(mac, connected, paired) {
		if (btActionProc.running || !mac) return
		btBusyMac = mac; btActionProc.targetMac = mac; btActionProc.doDisconnect = connected; btActionProc.isPaired = paired; btActionProc.running = true
	}
	function togglePrimaryNetwork() { if (ethIface !== "" && (!hasWifiHw || ethConnected)) toggleEthernet(); else if (hasWifiHw) runAndPoll("nmcli radio wifi " + (wifiEnabled ? "off" : "on")) }
	function applyNightLight() { runCmd("pkill -u \"$UID\" -x wlsunset 2>/dev/null" + (nightLightOn ? ("; wlsunset -t " + nightLightTemp + " -T " + (nightLightTemp + 1) + " &") : "")) }
	function toggleRecording() {
		if (isRecording) { runCmd("pkill -u \"$UID\" -INT -x wf-recorder; notify-send 'Screen Recorder' 'Saved in ~/Videos/Recordings'"); isRecording = false; recSeconds = 0 }
		else {
			let f = homeDir + "/Videos/Recordings/rec-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".mp4"
			let sn = (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.name) ? (Pipewire.defaultAudioSink.name + ".monitor") : ""
			let af = recMicAudio ? "-a" : ((recSysAudio && sn !== "") ? ("-a=\"" + sn + "\"") : "")
			if (recAreaSelect) { setPanel("none"); runCmd("g=$(slurp) || exit 0; wf-recorder -g \"$g\" " + af + " -f \"" + f + "\"") }
			else runCmd("wf-recorder " + af + " -f \"" + f + "\"")
			isRecording = true; recSeconds = 0
		}
	}

	// === INITIALIZATION, WATCHERS, IPC & TIMERS ===
	onHasBatteryChanged: { if (hasBattery && batHistory.length === 0) batHistory = [batPct] }
	onOnBatteryChanged: { if (pwrLoaded) pwrSwitchTimer.restart() }
	onMediaCardOpenChanged: { if (mediaCardOpen) syncMediaProg() }
	onTodayIsoChanged: { if (centerMode === "calendar") updateCalendar() }
	Component.onCompleted: {
		if (workspacesModel.count === 0) workspacesModel.append({ "idx": 1, "active": true, "occupied": true })
		updateCalendar()
		if (hasBattery && batHistory.length === 0) batHistory = [batPct]
		initPoll.running = true
		if (hyprSig !== "") hyprPoll.running = true
		checkFirstRunNiri()
	}

	FileView {
		id: eventsFile; path: root.homeDir + "/.config/quickshell/events.json"; watchChanges: true
		onFileChanged: reload()
		onLoaded: { try { let o = JSON.parse(text()); if (o && typeof o === "object") root.calEvents = o } catch (e) {} }
	}
	FileView {
		id: weatherLocFile; path: root.homeDir + "/.config/quickshell/weather.loc"; watchChanges: true
		onFileChanged: reload()
		onLoaded: root.weatherSavedLoc = text().trim()
	}
	FileView {
		id: powerFile; path: root.homeDir + "/.config/quickshell/power.json"; watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				let d = JSON.parse(text())
				if (d && typeof d === "object") {
					let copy = { "bat": Object.assign({}, root.pwrCfg.bat), "ac": Object.assign({}, root.pwrCfg.ac) }
					for (let k of ["bat", "ac"]) {
						if (d[k] && typeof d[k] === "object") {
							if (["quiet", "balanced", "performance"].indexOf(d[k].profile) >= 0) copy[k].profile = d[k].profile
							if (typeof d[k].screenOffMin === "number" && d[k].screenOffMin >= 0) copy[k].screenOffMin = Math.round(d[k].screenOffMin)
							if (["suspend", "hibernate", "suspend-then-hibernate", "none"].indexOf(d[k].sleepAction) >= 0) copy[k].sleepAction = d[k].sleepAction
							if (typeof d[k].sleepMin === "number" && d[k].sleepMin >= 0) copy[k].sleepMin = Math.round(d[k].sleepMin)
							if (["suspend", "hibernate", "suspend-then-hibernate", "lock", "ignore"].indexOf(d[k].lid) >= 0) copy[k].lid = d[k].lid
						}
					}
					root.pwrCfg = copy; root.pwrLoaded = true
				}
			} catch (e) {}
		}
	}
	FileView {
		id: colorFile; path: root.homeDir + "/.config/quickshell/colors.json"; blockLoading: true; watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				let d = JSON.parse(text())
				root.wallSwitching = false; wallSwitchTimeout.stop()
				let newWall = d.wallpaper ? String(d.wallpaper) : "", newFrame = d.wallFrame !== undefined ? String(d.wallFrame) : ""
				let newStatic = newWall !== "" ? (root.isVideoPath(newWall) ? (newFrame !== "" ? ("file://" + newFrame) : "") : ("file://" + newWall)) : ""
				if (d.silhouette !== undefined) root.wallpaperSilhouette = String(d.silhouette)
				if (newWall !== "" && newWall !== root.wallpaperPath) {
					if (root.wallTransitionActive) root.finishWallTransition()
					let wasLive = root.shouldPlayAnimation && root.liveMediaPath !== ""
					let doTrans = (root.wallpaperPath !== "" && root.animActive && root.cfgWallpaperTransition !== "none" && root.staticWallSource !== "" && newStatic !== "")
					if (doTrans) { root.prevWallSource = root.staticWallSource; root.prevWasLive = wasLive }
					root.wallpaperFrame = newFrame; root.wallpaperPath = newWall
					if (d.wallMode) root.animWallpapers = (d.wallMode === "animated")
					if (doTrans) root.wallTransitionActive = true; else root.syncLiveMedia()
				} else {
					if (newFrame !== root.wallpaperFrame) root.wallpaperFrame = newFrame
					if (d.wallMode) root.animWallpapers = (d.wallMode === "animated")
					if (!root.wallTransitionActive) root.syncLiveMedia()
				}
				if (d.uiBlur !== undefined && !root.isVM) root.cfgEnableBlur = Boolean(d.uiBlur)
				if (d.uiAnimations !== undefined) root.cfgEnableAnimations = Boolean(d.uiAnimations)
				if (d.firstRunDone !== undefined) root.firstRunDone = Boolean(d.firstRunDone)
				if (d.background) root.bg = d.background; if (d.foreground) root.fg = d.foreground
				let keys = ["color0", "color1", "color2", "color3", "color4", "color5", "color6", "color8"]
				for (let i = 0; i < keys.length; i++) if (d[keys[i]]) root[keys[i]] = d[keys[i]]
			} catch (e) {}
		}
	}

	PwObjectTracker { objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource] }
	Connections { target: root.sinkAudio; function onVolumeChanged() { root.triggerOsd("volume") } function onMutedChanged() { root.triggerOsd("volume") } }
	Connections { target: root.sourceAudio; function onVolumeChanged() { root.triggerOsd("mic") } function onMutedChanged() { root.triggerOsd("mic") } }

	Timer { id: wallRemapDelay; interval: 150; repeat: false; onTriggered: { root.wallJustRemapped = true; root.wallSurfaceReady = false; wallRemapRestore.restart() } }
	Timer { id: wallRemapRestore; interval: 40; repeat: false; onTriggered: { root.wallSurfaceReady = true; wallRemapCooldown.restart() } }
	Timer { id: wallRemapCooldown; interval: 600; repeat: false; onTriggered: root.wallJustRemapped = false }
	Timer { id: pwrInitTimer; interval: 1200; running: true; repeat: false; onTriggered: { root.pwrLoaded = true; root.applyIdleProfile() } }
	Timer { id: pwrSwitchTimer; interval: 400; repeat: false; onTriggered: { root.applyIdleProfile(); root.applySystemPower() } }
	Timer { id: osdTimer; interval: root.cfgBarAutoCloseMs; onTriggered: root.osdMode = "volume" }
	Timer { id: wsCollapseTimer; interval: root.cfgBarAutoCloseMs; onTriggered: { if (root.wsPillHovered) restart(); else root.wsExpanded = false } }
	Timer { id: autoCloseTimer; interval: root.cfgBarAutoCloseMs; onTriggered: { if ((root.centerMode === "calendar" || root.centerMode === "system") && !root.hasTextPrompt) root.setPanel("none") } }
	Timer { id: popupTimer; interval: 5000; onTriggered: root.popupNotifications = [] }
	Timer { id: hyprDebounce; interval: 45; repeat: false; onTriggered: hyprPoll.running = true }
	Timer { id: fsDebounce; interval: 60; repeat: false; onTriggered: root.runDpmsFsPoll(false, true) }
	Timer { id: brightDebounce; interval: 35; repeat: false; onTriggered: { if (root.hasBacklight && !brightPoll.running) brightPoll.running = true } }
	Timer { id: wallSwitchTimeout; interval: 10000; onTriggered: root.wallSwitching = false }
	Timer { id: brightApplyTimer; interval: 45; repeat: false; onTriggered: { if (root.brightnessPct !== root.lastSentBright) { root.lastSentBright = root.brightnessPct; root.runCmd("brightnessctl s " + root.brightnessPct + "%") } } }
	Timer { id: nightLightApplyTimer; interval: 80; repeat: false; onTriggered: root.applyNightLight() }
	Timer { id: displayPollTimer; interval: 800; repeat: false; onTriggered: { if (root.sysSubmenu === "display") root.requestSubPoll("display") } }
	Timer { id: deferPollTimer; interval: 55; repeat: false; onTriggered: root.pollCurrentView() }
	Timer { interval: 2000; running: root.centerMode === "system" && root.sysSubmenu === "cpu" && !root.screenLocked && !root.isMonitorDpmsOff; repeat: true; onTriggered: statPoll.running = true }
	Timer { interval: 120000; running: root.hasBattery; repeat: true; onTriggered: root.batHistory = root.pushHist(root.batHistory, root.batPct, 720) }
	Timer { id: weatherTimeout; interval: 10000; repeat: false; onTriggered: root.weatherLoading = false }
	Timer { interval: 1500; running: true; repeat: false; onTriggered: { root.fetchWeather(""); sysPoll.running = true } }
	Timer { interval: 1800000; running: !root.isMonitorDpmsOff; repeat: true; onTriggered: root.fetchWeather("") }
	Timer {
		id: mainTimer
		property bool highFreq: root.isRecording || (root.mediaCardOpen && root.mediaPlaying)
		property bool sysNetBt: root.centerMode === "system" && (root.sysSubmenu === "net" || root.sysSubmenu === "bt")
		property bool medFreq: !highFreq && (sysNetBt || (root.mediaPlaying && !root.screenLocked && !root.isMonitorDpmsOff && !(root.cfgPauseOnFullscreen && root.hasActiveFullWindow)))
		interval: (root.isMonitorDpmsOff && !root.isRecording) ? 60000 : (highFreq ? 1000 : (medFreq ? 3000 : (root.animWallpapers ? 15000 : 60000)))
		running: true; repeat: true; property int tick: 0
		onTriggered: {
			if (root.isRecording) root.recSeconds++
			if (root.mediaPlaying && !root.screenLocked && !root.isMonitorDpmsOff) root.syncMediaProg()
			if (!root.isMonitorDpmsOff) {
				if (sysNetBt && tick % (highFreq ? 6 : 2) === 0) sysPoll.running = true
				if (sysNetBt && tick % (root.sysSubmenu === "bt" ? (highFreq ? 9 : 3) : (highFreq ? 6 : 2)) === 0) root.requestSubPoll(root.sysSubmenu)
				if (root.weatherShort.includes("--") && tick > 0 && tick % (highFreq ? 300 : (medFreq ? 100 : 5)) === 0) root.fetchWeather("")
			}
			if ((root.animWallpapers || root.isMonitorDpmsOff) && (!highFreq || tick % 15 === 0)) root.runDpmsFsPoll(true, root.animWallpapers && root.niriSocket !== "")
			tick = (tick + 1) % 3600
		}
	}

	NotificationServer {
		id: notifServer
		onNotification: function(n) { n.tracked = true; let a = root.popupNotifications.slice(); a.unshift(n); if (a.length > 4) a.pop(); root.popupNotifications = a; popupTimer.restart() }
	}

	IpcHandler { target: "launcher"; function toggle(): void { root.setPanel("launcher", true) } }
	IpcHandler { target: "overview"; function toggle(): void { root.setPanel("overview", true) } function close(): void { if (root.centerMode === "overview") root.setPanel("none") } }
	IpcHandler { target: "controlcenter"; function toggle(): void { root.setPanel("system", true) } }
	IpcHandler { target: "lock"; function lock(): void { root.triggerLock() } }
	IpcHandler { target: "theme"; function reload(): void { colorFile.reload() } }
	IpcHandler { target: "bar"; function toggle(): void { root.barVisible = !root.barVisible } }

	// === SYSTEM POLLERS & ZERO-FORK EVENT STREAMS ===
	Process {
		id: wmStream; running: !root.screenLocked && (root.niriSocket !== "" || root.hyprSig !== "")
		command: root.niriSocket !== "" ? ["niri", "msg", "-j", "event-stream"] : ["bash", "-c", "exec socat -U - \"UNIX-CONNECT:${XDG_RUNTIME_DIR:-/run/user/$UID}/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock\" 2>/dev/null"]
		stdout: SplitParser {
			onRead: data => {
				if (root.niriSocket !== "") {
					try {
						let ev = JSON.parse(data)
						if (ev.WorkspacesChanged && Array.isArray(ev.WorkspacesChanged.workspaces)) {
							root.niriWorkspaces = ev.WorkspacesChanged.workspaces
							root.syncNiriWorkspaces()
						} else if (ev.WorkspaceActivated) {
							let id = ev.WorkspaceActivated.id, foc = Boolean(ev.WorkspaceActivated.focused), tOut = null
							for (let i = 0; i < root.niriWorkspaces.length; i++) if (root.niriWorkspaces[i].id === id) { tOut = root.niriWorkspaces[i].output; break }
							if (tOut !== null) {
								for (let i = 0; i < root.niriWorkspaces.length; i++) {
									let w = root.niriWorkspaces[i]
									if (w.output === tOut) w.is_active = (w.id === id)
									if (foc) w.is_focused = (w.id === id)
								}
								root.syncNiriWorkspaces()
							}
						} else if (ev.WorkspaceActiveWindowChanged) {
							let wid = ev.WorkspaceActiveWindowChanged.workspace_id, aid = ev.WorkspaceActiveWindowChanged.active_window_id
							for (let i = 0; i < root.niriWorkspaces.length; i++) if (root.niriWorkspaces[i].id === wid) { root.niriWorkspaces[i].active_window_id = aid; break }
							root.syncNiriWorkspaces()
						} else if (ev.WindowsChanged && Array.isArray(ev.WindowsChanged.windows)) {
							root.niriWindows = ev.WindowsChanged.windows; root.niriStreamSynced = true
							if (root.centerMode === "overview") root.syncNiriWindows()
							if (root.animWallpapers) fsDebounce.restart()
						} else if (ev.WindowOpenedOrChanged && ev.WindowOpenedOrChanged.window) {
							let nw = ev.WindowOpenedOrChanged.window, found = false
							for (let i = 0; i < root.niriWindows.length; i++) if (root.niriWindows[i].id === nw.id) { root.niriWindows[i] = nw; found = true; break }
							if (!found) root.niriWindows.push(nw)
							if (root.centerMode === "overview") root.syncNiriWindows()
							if (root.animWallpapers && nw.is_focused) fsDebounce.restart()
						} else if (ev.WindowClosed) {
							let cid = ev.WindowClosed.id
							root.niriWindows = root.niriWindows.filter(w => w.id !== cid)
							if (root.centerMode === "overview") root.syncNiriWindows()
							if (root.animWallpapers) fsDebounce.restart()
						} else if (ev.WindowFocusChanged) {
							let fid = ev.WindowFocusChanged.id
							for (let i = 0; i < root.niriWindows.length; i++) root.niriWindows[i].is_focused = (root.niriWindows[i].id === fid)
							if (root.animWallpapers) fsDebounce.restart()
						}
					} catch (e) {}
				} else if (data.startsWith("workspace") || data.startsWith("createworkspace") || data.startsWith("destroyworkspace") || (root.animWallpapers && (data.startsWith("activewindow") || data.startsWith("fullscreen")))) {
					hyprDebounce.restart()
				}
			}
		}
	}

	Process {
		id: backlightStream; running: root.hasBacklight && !root.screenLocked
		command: ["udevadm", "monitor", "-u", "-s", "backlight"]
		stdout: SplitParser { onRead: data => { if (data.includes("backlight")) brightDebounce.restart() } }
	}

	Process {
		id: brightPoll
		command: ["cat", root.backlightDir + "/brightness"]
		stdout: SplitParser {
			onRead: data => {
				let cur = parseInt(data.trim())
				if (isNaN(cur) || root.backlightMax <= 0) return
				let b = Math.max(0, Math.min(100, Math.round(cur * 100 / root.backlightMax)))
				if (root.lastBrightnessPct !== -1 && b !== root.lastBrightnessPct) root.triggerOsd("brightness")
				root.brightnessPct = b; root.lastBrightnessPct = b; root.lastSentBright = b
			}
		}
	}

	Process {
		id: initPoll
		command: ["bash", "-c", "
			u=$(awk -F: '$3>=1000 && $3<60000 && $1!=\"nobody\" && $1!=\"greeter\"{printf \"%s,\", tolower($1)}' /etc/passwd)
			ram_sl=$(udevadm info /sys/devices/virtual/dmi/id 2>/dev/null | awk -F= '/MEMORY_ARRAY_NUM_DEVICES=/{tot=$2} /MEMORY_DEVICE_[0-9]+_SIZE=/{used++; sz=int($2/1073741824); if(sz>0) s=(s?s\"+\":\"\") sz\"G\"} /MEMORY_DEVICE_[0-9]+_TYPE=/ && tp==\"\" && $2!=\"Unknown\"{tp=$2} END{if(used>0) printf \"%d/%d slots (%s%s)\", used, (tot>used?tot:used), s, (tp?\" \"tp:\"\")}')
			[[ -z \"$ram_sl\" ]] && ram_sl=\"1/1 slot (Unified / VM)\"
			has_bat=0; for bd in /sys/class/power_supply/BAT*; do [[ -d \"$bd\" ]] && { has_bat=1; break; }; done
			bl_dir=\"\"; bl_max=100; bl_pct=100
			for bl in /sys/class/backlight/*; do
				if [[ -r \"$bl/brightness\" && -r \"$bl/max_brightness\" ]]; then
					bl_dir=\"$bl\"; bl_max=$(<\"$bl/max_brightness\")
					(( bl_max > 0 )) && bl_pct=$(( $(<\"$bl/brightness\") * 100 / bl_max ))
					break
				fi
			done
			can_hib=0; grep -qw disk /sys/power/state 2>/dev/null && grep -qE '(^| )resume=' /proc/cmdline 2>/dev/null && ! grep -qE '(^| )hibernate=no( |$)' /proc/cmdline 2>/dev/null && ! grep -qE '\\[(integrity|confidentiality)\\]' /sys/kernel/security/lockdown 2>/dev/null && can_hib=1
			printf '%s|%s|%s|%s threads|%s|%d|%d|%s|%d|%d\\n' \"$(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo)\" \"$(uname -r)\" \"${u%,}\" \"$(nproc 2>/dev/null || echo 4)\" \"$ram_sl\" \"$has_bat\" \"$can_hib\" \"$bl_dir\" \"$bl_max\" \"$bl_pct\"
		"]
		stdout: SplitParser {
			onRead: data => {
				let p = data.trim().split("|")
				if (p.length >= 2) { root.cpuModel = p[0] || "CPU"; root.kernelVer = p[1] || "Linux" }
				if (p.length >= 3 && p[2] !== "") { let u = p[2].split(",").filter(x => x !== ""); if (u.length > 0) { root.usersList = u; let idx = u.indexOf(root.currentSessionUser); root.selectedUserIdx = idx >= 0 ? idx : 0 } }
				if (p.length >= 4) root.cpuThreads = p[3]; if (p.length >= 5) root.ramSlotsInfo = p[4]
				if (p.length >= 6) root.hasBattery = (p[5] === "1")
				if (p.length >= 7) {
					root.canHibernate = (p[6] === "1")
					if (root.canHibernate && !root.pwrLoaded) {
						let copy = { "bat": Object.assign({}, root.pwrCfg.bat), "ac": Object.assign({}, root.pwrCfg.ac) }
						copy.bat.sleepAction = "suspend-then-hibernate"; copy.bat.lid = "suspend-then-hibernate"
						root.pwrCfg = copy
					}
				}
				if (p.length >= 10) {
					root.backlightDir = p[7]; root.backlightMax = parseInt(p[8]) || 100
					let bp = parseInt(p[9]) || 100
					root.brightnessPct = bp; root.lastBrightnessPct = bp; root.lastSentBright = bp
				}
				root.audioReady = true
			}
		}
	}

	Process {
		id: hyprPoll
		environment: ({ "QS_ANIM": root.animWallpapers ? "1" : "0" })
		command: ["bash", "-c", "
			ws=$({ hyprctl activeworkspace -j; hyprctl workspaces -j; } 2>/dev/null | jq -rs 'if length>=2 then (.[0].id // 1) as $act | ([.[1][]? | select((.id // 0) > 0 and (.windows // 0) > 0) | .id]) as $occ | (([5, (if $act > 0 and $act <= 10 then $act else 1 end)] + [$occ[] | select(. <= 10)]) | max) as $mx | [range(1; $mx + 1) | . as $i | ($i|tostring) + \":\" + (if $i == $act then \"1\" else \"0\" end) + \":\" + (if ($occ | index($i)) != null then \"1\" else \"0\" end)] | join(\" \") else empty end' 2>/dev/null)
			fs=0; [[ \"$QS_ANIM\" == \"1\" ]] && hyprctl activewindow -j 2>/dev/null | grep -qE '\"fullscreen\": *(1|2|true)' && fs=1
			printf '%s|%d\\n' \"$ws\" \"$fs\"
		"]
		stdout: SplitParser {
			onRead: data => {
				let p = data.trim().split("|"); if (p.length < 2) return
				let items = p[0].trim().split(/\s+/), list = [], cur = root.lastActiveWs
				for (let i = 0; i < items.length; i++) {
					let kv = items[i].split(":")
					if (kv.length === 3) { let idx = parseInt(kv[0]), act = kv[1] === "1"; if (act) cur = idx; list.push({ "idx": idx, "active": act, "occupied": kv[2] === "1" || act }) }
				}
				root.applyWorkspaceState(list, cur)
				root.hasActiveFullWindow = (p[1] === "1")
			}
		}
	}

	Process {
		id: dpmsFsPoll
		property bool checkDpms: false; property bool checkFs: false
		environment: ({ "QS_DPMS_CHK": checkDpms ? "1" : "0", "QS_FS_CHK": checkFs ? "1" : "0" })
		command: ["bash", "-c", "
			fs=-1; dpms=-1
			if [[ \"$QS_FS_CHK\" == \"1\" && -n \"$NIRI_SOCKET\" ]]; then
				fs=0; niri msg focused-window 2>/dev/null | grep -qiE 'fullscreen.*yes|is_fullscreen.*true' && fs=1
			fi
			if [[ \"$QS_DPMS_CHK\" == \"1\" ]]; then
				dpms=0; conn=0; on_c=0
				for cd in /sys/class/drm/card*-*; do
					base=\"${cd##*/}\"; card=\"${base%%-*}\"; rstat=\"\"; bv=\"1\"
					[[ -r \"/sys/class/drm/$card/device/power/runtime_status\" ]] && read -r rstat < \"/sys/class/drm/$card/device/power/runtime_status\" 2>/dev/null || true
					[[ -r \"/sys/class/drm/$card/device/boot_vga\" ]] && read -r bv < \"/sys/class/drm/$card/device/boot_vga\" 2>/dev/null || true
					[[ \"$rstat\" == \"suspended\" && \"$bv\" == \"0\" ]] && continue
					[[ -r \"$cd/status\" && -r \"$cd/dpms\" ]] || continue
					read -r st < \"$cd/status\" 2>/dev/null || continue; [[ \"$st\" == \"connected\" ]] || continue
					conn=$((conn+1)); read -r ds < \"$cd/dpms\" 2>/dev/null || continue; [[ \"$ds\" == \"On\" ]] && on_c=$((on_c+1))
				done
				(( conn > 0 && on_c == 0 )) && dpms=1
			fi
			printf '%d|%d\\n' \"$fs\" \"$dpms\"
		"]
		stdout: SplitParser {
			onRead: data => {
				let p = data.trim().split("|"); if (p.length < 2) return
				if (p[0] === "0" || p[0] === "1") root.hasActiveFullWindow = (p[0] === "1")
				if (p[1] === "0" || p[1] === "1") root.isMonitorDpmsOff = (p[1] === "1")
			}
		}
	}

	Process {
		id: statPoll
		command: ["bash", "-c", "
			t=40000
			for tz in /sys/class/thermal/thermal_zone*; do [[ -f \"$tz/type\" && -f \"$tz/temp\" ]] || continue; case \"$(<\"$tz/type\")\" in *pkg*|*cpu*|*Tctl*|*k10temp*|*coretemp*) t=$(<\"$tz/temp\"); break ;; esac; done
			[[ \"$t\" -eq 40000 && -f /sys/class/thermal/thermal_zone0/temp ]] && t=$(</sys/class/thermal/thermal_zone0/temp)
			cpu_u=$(awk -v f=\"${XDG_RUNTIME_DIR:-/run/user/$UID}/qs_cpu\" '/^cpu /{u=$2+$3+$4+$6+$7+$8; tot=u+$5+$9; if((getline < f)>0){du=u-$1; dt=tot-$2} else {du=u; dt=tot}; close(f); print u, tot > f; close(f); print (dt>0 ? int(du*100/dt) : 0); exit}' /proc/stat)
			read -r ld _ < /proc/loadavg
			read -r up _ < /proc/uptime; up=${up%%.*}
			up_d=$((up/86400)); up_h=$(((up%86400)/3600)); up_m=$(((up%3600)/60))
			up_s=\"\"; (( up_d > 0 )) && up_s+=\"${up_d}d \"; (( up_h > 0 )) && up_s+=\"${up_h}h \"; up_s+=\"${up_m}m\"
			ram_s=$(awk '/^MemTotal:/{mt=$2} /^MemAvailable:/{ma=$2} END{printf \"%.1f / %.1f GiB|%d\", (mt-ma)/1048576, mt/1048576, (mt>0 ? int((mt-ma)*100/mt) : 0)}' /proc/meminfo)
			printf '%d|%d|%s|%s|%s\\n' \"${cpu_u:-0}\" \"$((t/1000))\" \"$ld\" \"$ram_s\" \"$up_s\"
		"]
		stdout: SplitParser {
			onRead: data => {
				let p = data.trim().split("|")
				if (p.length >= 6) {
					let cu = parseInt(p[0]) || 0, ct = parseInt(p[1]) || 40, rp = parseInt(p[4]) || 0
					root.cpuUsage = cu; root.cpuTemp = ct; root.cpuLoad = p[2]; root.ramInfo = p[3]; root.ramPct = rp; root.uptimeStr = p[5]
					root.cpuHistory = root.pushHist(root.cpuHistory, cu, 30); root.tempHistory = root.pushHist(root.tempHistory, ct, 30); root.ramHistory = root.pushHist(root.ramHistory, rp, 30)
				}
			}
		}
	}

	Process {
		id: diskPoll
		command: ["bash", "-c", "
			d_root=$(df -Ph / | awk 'NR==2{gsub(/%/,\"\",$5); printf \"%s / %s|%d\", $3, $2, $5}')
			d_sec=$(df -Ph | awk '$6 ~ /^\\/media\\//{printf \"%s: %s / %s (%s)\", $6, $3, $2, $5; exit}')
			printf '%s|%s\\n' \"$d_root\" \"${d_sec:-No secondary drive}\"
		"]
		stdout: SplitParser { onRead: data => { let p = data.trim().split("|"); if (p.length >= 3) { root.diskRootInfo = p[0]; root.diskRootPct = parseInt(p[1]) || 0; root.diskSecInfo = p[2] } } }
	}

	Process {
		id: batPoll
		command: ["bash", "-c", "
			bat_d=\"\"; for bd in /sys/class/power_supply/BAT*; do [[ -d \"$bd\" ]] && { bat_d=\"$bd\"; break; }; done
			if [[ -n \"$bat_d\" ]]; then
				ef=100; efd=100
				if [[ -r \"$bat_d/energy_full\" && -r \"$bat_d/energy_full_design\" ]]; then ef=$(<\"$bat_d/energy_full\"); efd=$(<\"$bat_d/energy_full_design\")
				elif [[ -r \"$bat_d/charge_full\" && -r \"$bat_d/charge_full_design\" ]]; then ef=$(<\"$bat_d/charge_full\"); efd=$(<\"$bat_d/charge_full_design\"); fi
				b_h=\"$(( ef * 100 / (efd > 0 ? efd : 100) ))%\"
				b_p=\"0.0 W\"
				if [[ -r \"$bat_d/power_now\" ]]; then b_p=$(awk -v p=\"$(<\"$bat_d/power_now\")\" 'BEGIN{w=p/1000000; printf \"%.1f W\", w<0?-w:w}')
				elif [[ -r \"$bat_d/current_now\" && -r \"$bat_d/voltage_now\" ]]; then b_p=$(awk -v c=\"$(<\"$bat_d/current_now\")\" -v v=\"$(<\"$bat_d/voltage_now\")\" 'BEGIN{w=(c*v)/1000000000000; printf \"%.1f W\", w<0?-w:w}'); fi
				b_c=\"N/A\"; if [[ -r \"$bat_d/cycle_count\" ]]; then b_c=$(<\"$bat_d/cycle_count\"); (( b_c < 0 )) && b_c=\"N/A\"; fi
				b_t=\"Li-ion\"; [[ -r \"$bat_d/technology\" ]] && b_t=$(<\"$bat_d/technology\")
			else b_h=\"AC Power\"; b_p=\"0.0 W\"; b_c=\"N/A\"; b_t=\"Virtual / AC\"; fi
			printf '%s|%s|%s|%s\\n' \"$b_h\" \"$b_p\" \"$b_c\" \"$b_t\"
		"]
		stdout: SplitParser { onRead: data => { let p = data.trim().split("|"); if (p.length >= 4) { root.batHealth = p[0]; root.batPowerDraw = p[1]; root.batCycles = p[2]; root.batTech = p[3] } } }
	}

	Process {
		id: overviewPoll
		command: root.hyprSig !== "" ? ["hyprctl", "clients", "-j"] : ["niri", "msg", "-j", "windows"]
		stdout: StdioCollector {
			id: overviewOut
			onStreamFinished: {
				try {
					let raw = JSON.parse(overviewOut.text.trim() || "[]"), out = []
					if (Array.isArray(raw)) {
						for (let i = 0; i < raw.length; i++) {
							let item = raw[i]
							if (root.hyprSig !== "") {
								let ws = (item.workspace && item.workspace.id) ? item.workspace.id : 0
								if (ws > 0 && item.address) out.push({ "ws": String(ws), "app": String(item.class || ""), "title": String(item.title || ""), "id": String(item.address) })
							} else if (item.id !== null && item.id !== undefined) {
								out.push({ "ws": String(item.workspace_id || ""), "app": String(item.app_id || ""), "title": String(item.title || ""), "id": String(item.id) })
							}
						}
					}
					root.overviewWindows = out
				} catch (e) { root.overviewWindows = [] }
			}
		}
	}

	Process {
		id: sysPoll
		command: ["bash", "-c", "
			IFS='|' read -r e_dev e_st w_hw w_con <<< \"$(nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev 2>/dev/null | awk -F: '$2==\"ethernet\"&&ed==\"\"{ed=$1;es=$3} $2==\"wifi\"{wh=1;if($3==\"connected\"&&wc==\"\")wc=$4} END{printf \"%s|%s|%d|%s\",ed,es,wh+0,wc}')\"
			e_on=0; e_ip=\"Disconnected\"
			if [[ \"$e_st\" == \"connected\" ]]; then e_on=1; e_ip=$(ip -4 -o addr show dev \"$e_dev\" 2>/dev/null | awk '{print $4; exit}'); [[ -z \"$e_ip\" ]] && e_ip=\"Connected\"; fi
			w_rad=\"disabled\"; [[ \"$w_hw\" == \"1\" ]] && w_rad=$(nmcli radio wifi 2>/dev/null)
			if [[ -n \"$w_con\" ]]; then net=\"$w_con\"; elif [[ \"$e_on\" -eq 1 ]]; then net=\"Ethernet\"; else net=\"Offline\"; fi
			bt_hw=0; bt_en=0; bt_name=\"No Adapter\"
			if compgen -G '/sys/class/bluetooth/hci*' >/dev/null 2>&1; then
				if rfkill list bluetooth 2>/dev/null | grep -q 'Soft blocked: yes'; then
					bt_hw=1; bt_en=0; bt_name=\"Off\"
				else
					IFS='|' read -r bt_hw bt_en bt_name <<< \"$(printf 'list\\nshow\\ninfo\\nquit\\n' | timeout 2 bluetoothctl 2>/dev/null | awk '
						{ gsub(/\\r/, \"\"); gsub(/\\033\\[[0-9;]*[A-Za-z]/, \"\") }
						/^Controller / { hw=1 }
						/Powered: yes/ { pw=1 }
						/Connected: yes/ { con=1 }
						/Device ([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/ { in_dev=1 }
						in_dev && /^[[:space:]]*Name:[[:space:]]*/ && !dname { sub(/^[[:space:]]*Name:[[:space:]]*/, \"\"); dname=$0 }
						END {
							if (!hw) printf \"0|0|No Adapter\"
							else if (!pw) printf \"1|0|Off\"
							else printf \"1|1|%s\", (con && dname != \"\" ? dname : \"On\")
						}')\"
				fi
			fi
			printf '%s|%d|%s|%d|%s|%s|%d|%d|%s\\n' \"${e_dev:-}\" \"$e_on\" \"$e_ip\" \"${w_hw:-0}\" \"${w_rad:-disabled}\" \"$net\" \"${bt_hw:-0}\" \"${bt_en:-0}\" \"${bt_name:-No Adapter}\"
		"]
		stdout: SplitParser {
			onRead: data => {
				let p = data.trim().split("|")
				if (p.length >= 9) {
					root.ethIface = p[0]; root.ethConnected = (p[1] === "1"); root.ethIp = p[2]
					root.hasWifiHw = (p[3] === "1"); root.wifiEnabled = (p[4] === "enabled") && root.hasWifiHw; root.netName = p[5]
					root.hasBtAdapter = (p[6] === "1"); root.btEnabled = (p[7] === "1"); root.btName = p[8]
				}
			}
		}
	}

	Process {
		id: subPoll
		property string activeSub: ""; property string queuedSub: ""
		environment: ({ "QS_SUB": activeSub, "QS_BT_EN": root.btEnabled ? "1" : "0" })
		command: ["bash", "-c", "
			sub=\"$QS_SUB\"
			if [[ \"$sub\" == \"net\" || \"$sub\" == \"prefetch\" ]]; then
				nets=$(nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID,CHAN,RATE,BARS dev wifi list --rescan no 2>/dev/null | awk -F: 'length($4)>0 {printf \"%s^%s^%s^%s^Ch %s • %s • %s • %s;\", ($1==\"*\"?\"1\":\"0\"), $2, ($3==\"\"?\"Open\":$3), $4, $5, $6, ($3==\"\"?\"Unsecured\":$3), $7; if(++n>=12) exit}')
				saved=$(nmcli -t -f NAME,TYPE connection show 2>/dev/null | awk -F: '$2==\"802-11-wireless\"{printf \"%s;\", $1}')
				printf 'NET:%s\\nSAVED:%s\\n' \"$nets\" \"$saved\"
			fi
			if [[ \"$sub\" == \"bt\" || ( \"$sub\" == \"prefetch\" && \"$QS_BT_EN\" == \"1\" ) ]]; then
				devs=\"\"
				if compgen -G '/sys/class/bluetooth/hci*' >/dev/null 2>&1; then
					devs=$(timeout 2 bluetoothctl devices 2>/dev/null | awk '/^Device ([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/{print; if(++n>=12) exit}')
				fi
				if [[ -n \"$devs\" ]]; then
					{ printf '%s\\n---INFO---\\n' \"$devs\"; awk '{printf \"info %s\\n\", $2} END{print \"quit\"}' <<< \"$devs\" | timeout 3 bluetoothctl 2>/dev/null; } | awk '
						/^---INFO---$/ { mode=1; next }
						!mode { mac=$2; sub(/^Device[[:space:]]+[^[:space:]]+[[:space:]]*/, \"\"); name[mac]=($0!=\"\"?$0:mac); order[++cnt]=mac; next }
						{
							gsub(/\\r/, \"\"); gsub(/\\033\\[[0-9;]*[A-Za-z]/, \"\")
							if (match($0, /Device ([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/)) { cur=substr($0, RSTART+7, 17); next }
							if (cur==\"\") next
							if ($0 ~ /Connected: yes/) con[cur]=1
							else if ($0 ~ /Paired: yes/) prd[cur]=1
							else if ($0 ~ /Icon:/ && !(cur in icn)) { sub(/.*Icon:[[:space:]]*/, \"\"); icn[cur]=$0 }
							else if ($0 ~ /Battery Percentage:/ && !(cur in bat)) { if (match($0, /\\([0-9]+\\)/)) bat[cur]=substr($0, RSTART+1, RLENGTH-2) \"%\" }
						}
						END {
							bts=\"\"; paired=\"\"
							for (i=1; i<=cnt; i++) {
								m=order[i]; c=con[m]+0; p=prd[m]+0; ic=(m in icn && icn[m]!=\"\" ? icn[m] : \"Device\"); bt=(m in bat && bat[m]!=\"\" ? \" • Bat: \" bat[m] : \"\")
								bts=bts c \"^\" m \"^\" name[m] \"^MAC: \" m \" • Type: \" ic bt \"^\" p \";\"
								if (p) paired=paired m \"^\" name[m] \";\"
							}
							printf \"BT:%s\\nPAIRED:%s\\n\", bts, paired
						}'
				else printf 'BT:\\nPAIRED:\\n'
				fi
			fi
			if [[ \"$sub\" == \"sound\" || \"$sub\" == \"mic\" || \"$sub\" == \"prefetch\" ]]; then
				wpctl status 2>/dev/null | awk '/^Audio/{a=1} /^Video|^Settings/{a=0} a&&/Sinks:/{m=1;next} a&&/Sources:/{m=2;next} a&&/Filters:|Streams:|[Ee]ndpoints:/{m=0} m&&/[0-9]+\\./{act=(index($0,\"*\")>0)?1:0; l=$0; sub(/^[^0-9]*/,\"\",l); id=l; sub(/\\..*/,\"\",id); sub(/^[0-9]+\\.[[:space:]]*/,\"\",l); sub(/[[:space:]]*\\[vol.*/,\"\",l); if(m==1)sk=sk id\"^\"l\"^\"act\";\"; else sr=sr id\"^\"l\"^\"act\";\"} END{printf \"SINK:%s\\nSRC:%s\\n\",sk,sr}'
			fi
			if [[ \"$sub\" == \"display\" || \"$sub\" == \"prefetch\" ]]; then
				if [[ -n \"$NIRI_SOCKET\" ]]; then
					disp=$(niri msg outputs 2>/dev/null | awk '/^Output /{if(name!=\"\")printf \"%s^%s^%s^%s;\",name,cur,scale,modes; name=$0; sub(/^.*\\(/,\"\",name); sub(/\\)[[:space:]]*$/,\"\",name); cur=\"1920x1080@60\"; scale=\"1.0\"; modes=\"\"; delete seen} /^[[:space:]]+[0-9]+x[0-9]+@/{m=$1; if($0~/\\([^)]*current[^)]*\\)/) cur=m; if(!(m in seen)){seen[m]=1; modes=modes (modes==\"\"?\"\":\",\") m}} /Scale:/{scale=$2} END{if(name!=\"\")printf \"%s^%s^%s^%s;\",name,cur,scale,modes}')
				elif [[ -n \"$HYPRLAND_INSTANCE_SIGNATURE\" ]]; then
					disp=$(hyprctl monitors 2>/dev/null | awk '/^Monitor /{if(name!=\"\")printf \"%s^%s^%s^%s;\",name,cur,scale,modes; name=$2; cur=\"1920x1080@60.00\"; scale=\"1.0\"; modes=\"\"; delete seen} /^[[:space:]]+[0-9]+x[0-9]+@/{split($1,a,\"@\"); cur=sprintf(\"%s@%.2f\",a[1],a[2]+0)} /^[[:space:]]+scale:/{scale=$2} /availableModes:/{for(i=2;i<=NF;i++){m=$i; sub(/Hz$/,\"\",m); split(m,a,\"@\"); if(a[1]!=\"\"&&a[2]!=\"\"){fm=sprintf(\"%s@%.2f\",a[1],a[2]+0); if(!(fm in seen)){seen[fm]=1; modes=modes (modes==\"\"?\"\":\",\") fm}}}} END{if(name!=\"\")printf \"%s^%s^%s^%s;\",name,cur,scale,modes}')
				fi
				printf 'DISP:%s\\n' \"$disp\"
			fi
		"]
		stdout: SplitParser {
			onRead: data => {
				let l = data.trim()
				if (l.startsWith("NET:")) root.netList = root.parseList(l.substring(4), 5, f => ({ "connected": f[0] === "1", "signal": f[1], "sec": f[2], "ssid": f[3], "id": f[3], "details": f[4] }))
				else if (l.startsWith("SAVED:")) root.savedWifiList = root.parseList(l.substring(6), 1, f => ({ "id": f[0], "name": f[0] }))
				else if (l.startsWith("BT:")) root.btList = root.parseList(l.substring(3), 5, f => ({ "connected": f[0] === "1", "id": f[1], "ssid": f[2], "signal": "", "sec": "", "details": f[3], "paired": f[4] === "1" }))
				else if (l.startsWith("PAIRED:")) root.pairedBtList = root.parseList(l.substring(7), 2, f => ({ "id": f[0], "name": f[1] }))
				else if (l.startsWith("SINK:")) root.audioSinks = root.parseList(l.substring(5), 3, f => ({ "id": f[0], "name": f[1], "active": f[2] === "1" }))
				else if (l.startsWith("SRC:")) root.audioSources = root.parseList(l.substring(4), 3, f => ({ "id": f[0], "name": f[1], "active": f[2] === "1" }))
				else if (l.startsWith("DISP:") && l !== root.lastDispRaw) {
					root.lastDispRaw = l
					root.monitorsList = root.parseList(l.substring(5), 4, f => { let m = f[3].split(",").filter(x => x !== ""); return { "name": f[0], "curMode": f[1], "scale": f[2], "modes": m.length ? m : [f[1]] } })
				}
			}
		}
		onExited: {
			if (queuedSub !== "" && root.centerMode === "system") {
				let next = queuedSub; queuedSub = ""; activeSub = next
				Qt.callLater(() => { if (!subPoll.running && root.centerMode === "system") subPoll.running = true })
			}
		}
	}

	Process {
		id: btActionProc
		property string targetMac: ""; property bool doDisconnect: false; property bool isPaired: false
		environment: ({ "QS_BT_MAC": targetMac, "QS_BT_DISC": doDisconnect ? "1" : "0", "QS_BT_PAIRED": isPaired ? "1" : "0" })
		command: ["bash", "-c", "
			mac=\"$QS_BT_MAC\"; [[ -n \"$mac\" ]] || exit 0
			if [[ \"$QS_BT_DISC\" == \"1\" ]]; then timeout 8 bluetoothctl disconnect \"$mac\" >/dev/null 2>&1
			else
				timeout 5 bluetoothctl power on >/dev/null 2>&1
				if [[ \"$QS_BT_PAIRED\" != \"1\" ]] && ! bluetoothctl info \"$mac\" 2>/dev/null | grep -q 'Paired: yes'; then
					timeout 18 bash -c 'mac=\"$1\"; (printf \"agent NoInputNoOutput\\ndefault-agent\\npair %s\\n\" \"$mac\"; for _ in 1 2 3 4 5 6 7 8; do sleep 1; bluetoothctl info \"$mac\" 2>/dev/null | grep -q \"Paired: yes\" && break; done; printf \"trust %s\\nconnect %s\\n\" \"$mac\" \"$mac\"; sleep 2; printf \"quit\\n\") | bluetoothctl >/dev/null 2>&1' _ \"$mac\"
				else
					timeout 5 bluetoothctl trust \"$mac\" >/dev/null 2>&1
					timeout 10 bluetoothctl connect \"$mac\" >/dev/null 2>&1
				fi
			fi
		"]
		onExited: { root.btBusyMac = ""; deferPollTimer.restart() }
	}

	// === NIRI OVERVIEW BACKDROP ===
	Variants {
		model: Quickshell.screens
		QsLayerWin {
			id: backdropWin; fullScreen: true; visible: !root.isHyprland && root.wallSurfaceReady
			WlrLayershell.layer: WlrLayer.Background; WlrLayershell.namespace: "wallpaper-backdrop"; color: root.bg
			property int maxTex: root.calcMaxTex(screen, devicePixelRatio, root.blurActive)
			Image { id: backdropWall; anchors.fill: parent; clip: true; source: root.staticWallSource; sourceSize: Qt.size(backdropWin.maxTex, backdropWin.maxTex); fillMode: Image.PreserveAspectCrop; asynchronous: true; cache: true; visible: !root.blurActive }
			MultiEffect { anchors.fill: parent; source: backdropWall; visible: root.blurActive && root.staticWallSource !== ""; blurEnabled: visible; blurMax: 32; blur: 0.85; autoPaddingEnabled: false }
			Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.35) }
		}
	}

	// === DESKTOP WALLPAPER & SILHOUETTE TRANSITION ENGINE ===
	Variants {
		model: Quickshell.screens
		QsLayerWin {
			id: wallWin; fullScreen: true; visible: root.wallSurfaceReady
			WlrLayershell.layer: WlrLayer.Background; WlrLayershell.namespace: "wallpaper"; color: root.bg
			property bool isPrimaryScreen: modelData === Quickshell.screens[0]
			property string effTrans: (!isPrimaryScreen && root.cfgWallpaperTransition === "swarm") ? "crossfade" : root.cfgWallpaperTransition
			property int maxTex: root.calcMaxTex(screen, devicePixelRatio, false)
			property bool desktopMediaActive: !root.screenLocked && !(root.cfgPauseOnScreenOff && root.isMonitorDpmsOff) && (root.liveMediaIsVideo || root.liveMediaIsGif) && root.liveMediaPath !== "" && (root.wallTransitionActive ? root.prevWasLive : root.shouldPlayAnimation)
			property string lastGeom: ""
			function checkGeom() {
				if (!visible || width <= 0 || height <= 0) return
				let g = width + "x" + height + "@" + devicePixelRatio.toFixed(2)
				if (root.wallJustRemapped) { lastGeom = g; return }
				if (lastGeom !== "" && lastGeom !== g) root.scheduleWallRefresh()
				lastGeom = g
			}
			Connections { target: root; function onWallJustRemappedChanged() { if (!root.wallJustRemapped && wallWin.visible && wallWin.width > 0 && wallWin.height > 0) wallWin.lastGeom = wallWin.width + "x" + wallWin.height + "@" + wallWin.devicePixelRatio.toFixed(2) } }
			onWidthChanged: checkGeom()
			onHeightChanged: checkGeom()
			onDevicePixelRatioChanged: checkGeom()

			Item {
				id: wallContainer; anchors.fill: parent; clip: true
				Image { id: baseStaticWall; anchors.fill: parent; clip: true; source: root.staticWallSource; sourceSize: Qt.size(wallWin.maxTex, wallWin.maxTex); fillMode: Image.PreserveAspectCrop; asynchronous: true; cache: true; smooth: true }
				Item {
					id: topMediaLayer; anchors.fill: parent; visible: wallWin.desktopMediaActive || root.wallTransitionActive
					opacity: (root.wallTransitionActive && wallWin.effTrans !== "swarm") ? (1.0 - transLoader.progVal) : 1.0
					scale: (root.wallTransitionActive && wallWin.effTrans === "zoom") ? (1.0 + transLoader.progVal * 0.08) : 1.0
					layer.enabled: root.wallTransitionActive && wallWin.effTrans === "swarm" && transLoader.maskItem !== null; layer.smooth: true
					layer.effect: MultiEffect { maskEnabled: true; maskInverted: true; maskSource: transLoader.maskItem }
					Image { anchors.fill: parent; clip: true; visible: root.wallTransitionActive && root.prevWallSource !== ""; source: root.wallTransitionActive ? root.prevWallSource : ""; sourceSize: Qt.size(wallWin.maxTex, wallWin.maxTex); fillMode: Image.PreserveAspectCrop; asynchronous: false; cache: false }
					Loader { anchors.fill: parent; active: wallWin.desktopMediaActive; sourceComponent: QsWallMedia { anchors.fill: parent; activeVideo: root.liveMediaIsVideo; activeGif: root.liveMediaIsGif; mediaPath: root.liveMediaPath } }
				}
				Loader {
					id: transLoader; anchors.fill: parent; active: root.wallTransitionActive && root.prevWallSource !== ""
					property real progVal: item ? item.prog : 0.0; property var maskItem: item ? item.maskCanvas : null
					sourceComponent: Item {
						id: transRoot; anchors.fill: parent
						property alias maskCanvas: oldMaskCanvas
						property real prog: 0.0; property int fgw: 360; property int fgh: 202; property int sw: 640
						property int sh: Math.max(240, Math.min(440, Math.round(sw * (height > 0 ? height : 900) / Math.max(1, width > 0 ? width : 1440))))
						property int numInB: 120; property int numOutB: 180; property int lastInB: -1; property int lastOutB: -1; property real fillSz: 3.0
						property var contourPts: []; property var inBuckets: []; property var outBuckets: []
						property bool interiorClosed: false; property bool outlineFinished: false; property bool maskCleared: false; property bool mapReady: false; property bool started: false

						function traceContour(ctx, w, h, maxCount) {
							var pts = contourPts, n = maxCount > 0 ? Math.min(pts.length, maxCount) : pts.length
							if (n < 2) return false
							ctx.beginPath(); ctx.moveTo(pts[0].u * w, pts[0].v * h)
							for (var i = 1; i < n; i++) ctx.lineTo(pts[i].u * w, pts[i].v * h)
							if (maxCount <= 0 || maxCount >= pts.length) ctx.closePath()
							return true
						}
						function buildSilhouetteMap() {
							if (mapReady) return
							var ftot = fgw * fgh, mask = new Uint8Array(ftot), sil = root.wallpaperSilhouette
							var imgW = baseStaticWall.implicitWidth > 0 ? baseStaticWall.implicitWidth : 1920, imgH = baseStaticWall.implicitHeight > 0 ? baseStaticWall.implicitHeight : 1080
							var scrW = width > 0 ? width : 1920, scrH = height > 0 ? height : 1080, sc = Math.max(scrW / imgW, scrH / imgH), dW = imgW * sc, dH = imgH * sc
							var cropU0 = Math.max(0.0, (dW - scrW) * 0.5 / dW), cropUSpan = Math.min(1.0 - cropU0, scrW / dW)
							var cropV0 = Math.max(0.0, (dH - scrH) * 0.5 / dH), cropVSpan = Math.min(1.0 - cropV0, scrH / dH)
							var activeCnt = 0
							if (sil && sil.length >= ftot) for (var r = 1; r < fgh - 1; r++) { var ro = r * fgw; for (var c = 1; c < fgw - 1; c++) if (sil.charCodeAt(ro + c) >= 56) { mask[ro + c] = 1; activeCnt++ } }
							if (activeCnt < 150 || activeCnt > ftot * 0.85) {
								mask.fill(0)
								for (var r2 = 1; r2 < fgh - 1; r2++) { var ro2 = r2 * fgw, dy2 = (r2 / fgh) - 0.5; for (var c2 = 1; c2 < fgw - 1; c2++) { var dx2 = (c2 / fgw) - 0.5; if ((dx2 * dx2 * 2.8 + dy2 * dy2 * 3.2) < 0.16) mask[ro2 + c2] = 1 } }
							}
							var sx = -1, sy = -1
							for (var ry = 1; ry < fgh - 1 && sx < 0; ry++) { var rOff = ry * fgw; for (var rx = 1; rx < fgw - 1; rx++) if (mask[rOff + rx] === 1) { sx = rx; sy = ry; break } }
							var rawLoop = []
							if (sx >= 0) {
								var ddx = [1, 1, 0, -1, -1, -1, 0, 1], ddy = [0, 1, 1, 1, 0, -1, -1, -1], cx = sx, cy = sy, bDir = 4, firstDir = -1
								for (var step = 0; step < 16000; step++) {
									rawLoop.push({ x: cx, y: cy }); var found = -1, startD = (bDir + 1) & 7
									for (var k = 0; k < 8; k++) { var dir = (startD + k) & 7; if (mask[(cy + ddy[dir]) * fgw + (cx + ddx[dir])] === 1) { found = dir; break } }
									if (found < 0) break
									if (firstDir < 0) firstDir = found
									else if (cx === sx && cy === sy && found === firstDir) { rawLoop.pop(); break }
									cx += ddx[found]; cy += ddy[found]; bDir = (found + ((found & 1) ? 5 : 6)) & 7
								}
							}
							if (rawLoop.length > 480) { var sub = [], stride = rawLoop.length / 480.0; for (var si = 0; si < 480; si++) sub.push(rawLoop[Math.floor(si * stride)]); rawLoop = sub }
							for (var pass = 0; pass < 2 && rawLoop.length > 6; pass++) {
								var sm = [], rlen = rawLoop.length
								for (var bi = 0; bi < rlen; bi++) { var p0 = rawLoop[(bi - 1 + rlen) % rlen], p1 = rawLoop[bi], p2 = rawLoop[(bi + 1) % rlen]; sm.push({ x: p0.x * 0.25 + p1.x * 0.50 + p2.x * 0.25, y: p0.y * 0.25 + p1.y * 0.50 + p2.y * 0.25 }) }
								rawLoop = sm
							}
							var normLoop = [], invGw = 1.0 / (fgw - 1), invGh = 1.0 / (fgh - 1)
							for (var ni = 0; ni < rawLoop.length; ni++) normLoop.push({ u: (rawLoop[ni].x * invGw - cropU0) / cropUSpan, v: (rawLoop[ni].y * invGh - cropV0) / cropVSpan })
							if (normLoop.length < 3) for (var ei = 0; ei < 96; ei++) { var ea = (ei / 96.0) * Math.PI * 2.0; normLoop.push({ u: 0.5 + Math.cos(ea) * 0.16, v: 0.5 + Math.sin(ea) * 0.22 }) }
							contourPts = normLoop

							var dw = 180, dh = 101, dtot = dw * dh, dMask = new Uint8Array(dtot), dist = new Float32Array(dtot); dist.fill(100000.0)
							for (var dy0 = 0; dy0 < dh; dy0++) {
								var mr0 = Math.min(fgh - 1, dy0 * 2) * fgw, mr1 = Math.min(fgh - 1, dy0 * 2 + 1) * fgw, dr = dy0 * dw
								for (var dx0 = 0; dx0 < dw; dx0++) { var mc0 = Math.min(fgw - 1, dx0 * 2), mc1 = Math.min(fgw - 1, dx0 * 2 + 1); dMask[dr + dx0] = (mask[mr0 + mc0] | mask[mr0 + mc1] | mask[mr1 + mc0] | mask[mr1 + mc1]) }
							}
							for (var by = 0; by < dh; by++) {
								var brow = by * dw
								for (var bx = 0; bx < dw; bx++) { var bi0 = brow + bx; if (dMask[bi0] === 1 && (bx === 0 || bx === dw - 1 || by === 0 || by === dh - 1 || dMask[bi0 - 1] === 0 || dMask[bi0 + 1] === 0 || dMask[bi0 - dw] === 0 || dMask[bi0 + dw] === 0)) dist[bi0] = 0.0 }
							}
							for (var fy0 = 0; fy0 < dh; fy0++) {
								var frow = fy0 * dw
								for (var fx0 = 0; fx0 < dw; fx0++) {
									var fi = frow + fx0, fv = dist[fi]
									if (fx0 > 0) fv = Math.min(fv, dist[fi - 1] + 1.0)
									if (fy0 > 0) { fv = Math.min(fv, dist[fi - dw] + 1.0); if (fx0 > 0) fv = Math.min(fv, dist[fi - dw - 1] + 1.4142); if (fx0 < dw - 1) fv = Math.min(fv, dist[fi - dw + 1] + 1.4142) }
									dist[fi] = fv
								}
							}
							var xMinC = Math.floor(cropU0 * (dw - 1)), xMaxC = Math.ceil((cropU0 + cropUSpan) * (dw - 1)), yMinC = Math.floor(cropV0 * (dh - 1)), yMaxC = Math.ceil((cropV0 + cropVSpan) * (dh - 1)), maxIn = 1.0, maxOut = 1.0
							for (var fy1 = dh - 1; fy1 >= 0; fy1--) {
								var rrow = fy1 * dw
								for (var fx1 = dw - 1; fx1 >= 0; fx1--) {
									var ri = rrow + fx1, rv = dist[ri]
									if (fx1 < dw - 1) rv = Math.min(rv, dist[ri + 1] + 1.0)
									if (fy1 < dh - 1) { rv = Math.min(rv, dist[ri + dw] + 1.0); if (fx1 < dw - 1) rv = Math.min(rv, dist[ri + dw + 1] + 1.4142); if (fx1 > 0) rv = Math.min(rv, dist[ri + dw - 1] + 1.4142) }
									dist[ri] = rv
									if (fx1 >= xMinC && fx1 <= xMaxC && fy1 >= yMinC && fy1 <= yMaxC) { if (dMask[ri] === 1) { if (rv > maxIn) maxIn = rv } else if (rv > maxOut) maxOut = rv }
								}
							}

							var inB = new Array(numInB), outB = new Array(numOutB)
							for (var i0 = 0; i0 < numInB; i0++) inB[i0] = []
							for (var o0 = 0; o0 < numOutB; o0++) outB[o0] = []
							var nx = 300, ny = Math.max(120, Math.round(nx * sh / sw))
							var stepX = sw / nx, stepY = sh / ny; fillSz = Math.max(stepX, stepY) * 1.28
							var rng = 4242 + activeCnt * 31
							function rand() { rng = (rng * 1664525 + 1013904223) >>> 0; return rng / 4294967296.0 }
							var s1 = rand() * 6.283, s2 = rand() * 6.283
							function fbm(u, v) { return ((Math.sin(u * 10.5 + v * 7.3 + s1) * Math.cos(u * 6.7 - v * 11.1 + s2)) * 0.62 + (Math.sin(u * 23.1 - v * 19.7 + s2 * 1.6) * Math.cos(u * 18.3 + v * 25.1 - s1)) * 0.38) * 0.5 + 0.5 }
							function pack(x, y, code) { return (code << 20) | (Math.max(0, Math.min(sh - 1, Math.round(y))) << 10) | Math.max(0, Math.min(sw - 1, Math.round(x))) }

							for (var gy = 0; gy <= ny; gy++) {
								var baseY = (gy / ny) * sh, vS = gy / ny, vImg = cropV0 + vS * cropVSpan
								var my = Math.max(0, Math.min(fgh - 1, Math.round(vImg * (fgh - 1)))), dfy = Math.max(0.0, Math.min(dh - 1, vImg * (dh - 1))), iy0 = Math.floor(dfy), iy1 = Math.min(dh - 1, iy0 + 1), wy = dfy - iy0
								for (var gx = 0; gx <= nx; gx++) {
									var baseX = (gx / nx) * sw, uS = gx / nx, uImg = cropU0 + uS * cropUSpan
									var mx = Math.max(0, Math.min(fgw - 1, Math.round(uImg * (fgw - 1)))), dfx = Math.max(0.0, Math.min(dw - 1, uImg * (dw - 1))), ix0 = Math.floor(dfx), ix1 = Math.min(dw - 1, ix0 + 1), wx = dfx - ix0
									var dVal = (1 - wy) * ((1 - wx) * dist[iy0 * dw + ix0] + wx * dist[iy0 * dw + ix1]) + wy * ((1 - wx) * dist[iy1 * dw + ix0] + wx * dist[iy1 * dw + ix1])
									var org = fbm(uS, vS), jit = rand(), isIn = mask[my * fgw + mx] === 1
									var sp1x = baseX + (rand() - 0.5) * stepX * 1.4, sp1y = baseY + (rand() - 0.5) * stepY * 1.4
									var sp2x = baseX + (rand() - 0.5) * stepX * 1.4, sp2y = baseY + (rand() - 0.5) * stepY * 1.4
									var fx = baseX + (rand() - 0.5) * stepX * 0.45, fy = baseY + (rand() - 0.5) * stepY * 0.45
									var dNorm = Math.min(1.0, dVal / (isIn ? maxIn : maxOut))
									var tVal = (dNorm * ((isIn ? 0.58 : 0.60) + org * (isIn ? 0.34 : 0.32) + jit * 0.24) + jit * (isIn ? 0.03 : 0.02)) / (isIn ? 1.19 : 1.18)
									var nB = isIn ? numInB : numOutB, bkts = isIn ? inB : outB, off3 = isIn ? 8 : 9
									var bIdx = Math.max(0, Math.min(nB - 1, Math.floor(tVal * (nB - off3 - 1))))
									bkts[bIdx].push(pack(sp1x, sp1y, 0)); bkts[Math.min(nB - 1, bIdx + 3)].push(pack(sp2x, sp2y, 1)); bkts[Math.min(nB - 1, bIdx + off3)].push(pack(fx, fy, 2))
								}
							}
							inBuckets = inB; outBuckets = outB; lastInB = -1; lastOutB = -1; interiorClosed = false; outlineFinished = false; maskCleared = false; mapReady = true
						}

						Canvas {
							id: oldMaskCanvas; width: transRoot.sw; height: transRoot.sh; visible: false; layer.enabled: wallWin.effTrans === "swarm"; layer.smooth: true
							onPaint: {
								var ctx = getContext("2d")
								if (!transRoot.mapReady || !transRoot.maskCleared) { ctx.reset(); ctx.clearRect(0, 0, width, height); transRoot.maskCleared = true }
								if (!transRoot.mapReady || transRoot.prog < 0.20) return
								ctx.fillStyle = "#ffffff"
								if (transRoot.prog >= 0.985) { ctx.fillRect(0, 0, width, height); return }
								var s0 = 1.35, s1 = 1.95, s2 = transRoot.fillSz, h0 = s0 * 0.5, h1 = s1 * 0.5, h2 = s2 * 0.5
								function paintRange(bkts, fromB, toB) {
									for (var b = fromB; b <= toB; b++) {
										var arr = bkts[b]; if (!arr) continue
										for (var i = 0; i < arr.length; i++) {
											var v = arr[i], x = v & 1023, y = (v >> 10) & 1023, c = (v >> 20) & 3
											if (c === 0) ctx.fillRect(x - h0, y - h0, s0, s0); else if (c === 1) ctx.fillRect(x - h1, y - h1, s1, s1); else ctx.fillRect(x - h2, y - h2, s2, s2)
										}
									}
								}
								var uIn = Math.max(0.0, Math.min(1.0, (transRoot.prog - 0.20) / 0.34)), targetIn = Math.min(transRoot.numInB - 1, Math.floor(uIn * transRoot.numInB))
								if (targetIn > transRoot.lastInB && !transRoot.interiorClosed) {
									ctx.save()
									if (transRoot.traceContour(ctx, width, height, 0)) { ctx.clip(); paintRange(transRoot.inBuckets, transRoot.lastInB + 1, targetIn); if (uIn >= 0.95) { ctx.fill(); transRoot.interiorClosed = true } }
									ctx.restore(); transRoot.lastInB = targetIn
								}
								var uOut = Math.max(0.0, Math.min(1.0, (transRoot.prog - 0.54) / 0.44))
								if (uOut > 0.0) {
									if (!transRoot.interiorClosed) { ctx.save(); if (transRoot.traceContour(ctx, width, height, 0)) ctx.fill(); ctx.restore(); transRoot.interiorClosed = true }
									var targetOut = Math.min(transRoot.numOutB - 1, Math.floor((0.45 * uOut + 0.55 * uOut * uOut) * transRoot.numOutB))
									if (targetOut > transRoot.lastOutB) { paintRange(transRoot.outBuckets, transRoot.lastOutB + 1, targetOut); transRoot.lastOutB = targetOut }
								}
							}
						}
						Canvas {
							id: outlineCanvas; anchors.fill: parent; visible: wallWin.effTrans === "swarm" && transRoot.prog < 0.70
							opacity: transRoot.prog < 0.54 ? 1.0 : Math.max(0.0, 1.0 - (transRoot.prog - 0.54) / 0.16)
							onPaint: {
								var ctx = getContext("2d"); ctx.reset(); if (!transRoot.mapReady) return
								var drawFrac = Math.min(1.0, transRoot.prog / 0.26), maxPts = drawFrac >= 0.999 ? 0 : Math.max(2, Math.floor(transRoot.contourPts.length * drawFrac))
								if (transRoot.traceContour(ctx, width, height, maxPts)) { ctx.strokeStyle = root.color4.toString(); ctx.lineWidth = 2.4; ctx.lineCap = "round"; ctx.lineJoin = "round"; ctx.stroke() }
								if (drawFrac >= 0.999) transRoot.outlineFinished = true
							}
						}
						NumberAnimation { id: swarmAnim; target: transRoot; property: "prog"; from: 0.0; to: 1.0; duration: root.cfgWallpaperTransitionMs; easing.type: Easing.Linear; onStopped: root.finishWallTransition() }
						Timer { interval: 3000; running: !transRoot.started; repeat: false; onTriggered: root.finishWallTransition() }
						onProgChanged: { if (wallWin.effTrans === "swarm") { if (transRoot.prog >= 0.20) oldMaskCanvas.requestPaint(); if (!transRoot.outlineFinished) outlineCanvas.requestPaint() } }
						function startWhenReady() {
							if (started) return
							if (baseStaticWall.status === Image.Error) { root.finishWallTransition(); return }
							if (baseStaticWall.status === Image.Ready) { started = true; if (wallWin.effTrans === "swarm") { buildSilhouetteMap(); oldMaskCanvas.requestPaint(); outlineCanvas.requestPaint() } swarmAnim.start() }
						}
						Connections { target: baseStaticWall; function onStatusChanged() { transRoot.startWhenReady() } }
						Component.onCompleted: startWhenReady()
					}
				}
			}
		}
	}

	// === TOP SPACER & CLICK-OUTSIDE BACKDROP ===
	Variants {
		model: Quickshell.screens
		QsLayerWin {
			visible: root.barVisible
			WlrLayershell.layer: WlrLayer.Top; WlrLayershell.namespace: "waybar-spacer"; WlrLayershell.exclusionMode: ExclusionMode.Normal; exclusiveZone: 40
			anchors.left: true; anchors.right: true; implicitHeight: 40
		}
	}
	Variants {
		model: Quickshell.screens
		QsLayerWin {
			fullScreen: true; visible: root.centerMode !== "none" && !root.screenLocked
			WlrLayershell.layer: WlrLayer.Top; WlrLayershell.namespace: "qs-backdrop"
			MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onClicked: root.setPanel("none") }
		}
	}

	// === DYNAMIC ISLAND TOP BAR ===
	Variants {
		model: Quickshell.screens
		Scope {
			id: islandWin
			required property var modelData
			property int pad: (root.isHyprland && !root.blurActive) ? 10 : 0
			property int scrW: modelData ? modelData.width : 1920
			property bool isFocusTarget: root.activeScreen !== null ? (modelData === root.activeScreen) : (modelData === Quickshell.screens[0])

			property bool hoverPreviewReady: false
			property bool liveHoverPreview: hoverPreviewReady && root.centerMode === "none"
			property bool liveCalOpen: isFocusTarget && root.centerMode === "calendar"
			property bool liveSysOpen: isFocusTarget && root.centerMode === "system"
			property bool liveLauncherOpen: isFocusTarget && root.centerMode === "launcher"
			property bool liveOverviewOpen: isFocusTarget && root.centerMode === "overview"
			property string centerTargetKey: liveLauncherOpen ? "launcher" : (liveOverviewOpen ? "overview" : (liveSysOpen ? "system" : ((liveCalOpen || liveHoverPreview) ? "cal" : "")))
			property bool lastWasCal: false
			property bool lastWasModal: false
			onLiveCalOpenChanged: { if (liveCalOpen) lastWasCal = true }
			onLiveHoverPreviewChanged: { if (liveHoverPreview) { lastWasCal = false; lastWasModal = false } }
			property bool islandOnOverlay: root.centerMode !== "none" || (centerTrans.isClosingToEmpty && lastWasModal)
			property int centerActiveW: centerPanelWin.visible ? 380 : centerCompactPill.compactW

			property bool leftHoverLatched: false
			property bool hasMedia: root.activePlayer !== null
			property bool liveWsStrip: root.wsExpanded || (!hasMedia && leftHoverLatched)
			property bool liveMediaCard: hasMedia && !root.wsExpanded && leftHoverLatched
			property string liveLeftMode: liveMediaCard ? "media" : (liveWsStrip ? "ws" : "compact")
			property int wsStripW: Math.max(40, workspacesModel.count * 26 + Math.max(0, workspacesModel.count - 1) * 6 + 16)
			readonly property bool leftAnyHovered: leftCompactHover.hovered || leftWsHover.hovered || leftMediaHover.hovered
			readonly property bool anyPillHovered: leftAnyHovered || centerCompactHover.hovered || centerPanelHover.hovered || rightHover.hovered
			onLeftAnyHoveredChanged: {
				root.wsPillHovered = leftAnyHovered
				if (leftAnyHovered) {
					leftHideTimer.stop()
					if (!leftHoverLatched) Qt.callLater(() => { if (islandWin.leftAnyHovered) islandWin.leftHoverLatched = true })
				} else {
					leftHideTimer.restart()
				}
			}
			onAnyPillHoveredChanged: {
				if (anyPillHovered) { root.activeScreen = modelData; autoCloseTimer.stop(); previewHideTimer.stop() }
				else {
					hoverPreviewTimer.stop()
					if (hoverPreviewReady) previewHideTimer.restart()
					if (isFocusTarget && (root.centerMode === "calendar" || root.centerMode === "system") && !root.hasTextPrompt) autoCloseTimer.restart()
				}
			}
			function grabKeyboardNow() {
				if (!isFocusTarget) return
				if (root.centerMode === "launcher" && !launcherSearchInput.activeFocus) launcherSearchInput.forceActiveFocus()
				else if (panelLoader.item && panelLoader.item.focusPrompt) panelLoader.item.focusPrompt()
			}
			Timer { id: focusTimer1; interval: 30; repeat: false; onTriggered: islandWin.grabKeyboardNow() }
			Timer { id: hoverPreviewTimer; interval: 90; repeat: false; onTriggered: { if (centerCompactHover.hovered && root.centerMode === "none") islandWin.hoverPreviewReady = true } }
			Timer { id: previewHideTimer; interval: 220; repeat: false; onTriggered: { if (!islandWin.anyPillHovered) islandWin.hoverPreviewReady = false } }
			Timer { id: leftHideTimer; interval: 220; repeat: false; onTriggered: { if (!islandWin.leftAnyHovered) islandWin.leftHoverLatched = false } }
			Connections {
				target: root
				function onCenterModeChanged() {
					if (root.centerMode !== "none") islandWin.lastWasModal = true
					islandWin.hoverPreviewReady = false; hoverPreviewTimer.stop()
					if (root.centerMode === "launcher" && islandWin.isFocusTarget) { launcherSearchInput.text = ""; focusTimer1.restart() }
				}
				function onWifiPromptSsidChanged() { if (root.wifiPromptSsid !== "" && islandWin.isFocusTarget) focusTimer1.restart() }
				function onWeatherLocPromptChanged() { if (root.weatherLocPrompt && islandWin.isFocusTarget) focusTimer1.restart() }
				function onEventInputActiveChanged() { if (root.eventInputActive && islandWin.isFocusTarget) focusTimer1.restart() }
				function onScreenLockedChanged() { if (root.screenLocked) { leftWsTrans.snap(); leftMediaTrans.snap(); centerTrans.snap() } }
			}

			// --- Left Pill Windows (Compact, Workspaces Strip & Media Card - Zero Horizontal Resize Ghosting) ---
			QsLayerWin {
				id: leftCompactWin; modelData: islandWin.modelData
				visible: root.barVisible && !root.screenLocked && leftWsTrans.activeKey === "" && leftMediaTrans.activeKey === ""
				WlrLayershell.layer: islandWin.islandOnOverlay ? WlrLayer.Overlay : WlrLayer.Top; WlrLayershell.namespace: "waybar"
				anchors.right: true
				margins.top: 8 - islandWin.pad
				margins.right: Math.max(0, Math.min(islandWin.scrW - 40 - islandWin.pad * 2, Math.round((islandWin.scrW + islandWin.centerActiveW) / 2) + 10 - islandWin.pad))
				implicitWidth: 40 + islandWin.pad * 2
				implicitHeight: 40 + islandWin.pad * 2
				onVisibleChanged: { if (visible && root.animMs > 0 && !root.screenLocked) leftCompactFadeAnim.restart(); else leftCompactPill.opacity = 1.0 }

				QsShadow { target: leftCompactPill; targetRadius: leftCompactPill.radius }
				Rectangle {
					id: leftCompactPill; anchors { fill: parent; margins: islandWin.pad }
					radius: 20; color: root.withAlpha(root.bg, root.panelAlpha); clip: true
					border.width: islandWin.hasMedia ? 0 : 1
					border.color: leftCompactHover.hovered ? root.color4 : root.withAlpha(root.color4, 0.6)
					Behavior on border.color { ColorAnimation { duration: root.hoverMs } }
					NumberAnimation { id: leftCompactFadeAnim; target: leftCompactPill; property: "opacity"; from: 0.45; to: 1.0; duration: Math.round(root.animMs * 0.55); easing.type: Easing.OutCubic }
					QsWinHover { id: leftCompactHover; track: leftCompactWin.visible }
					MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onWheel: wheel => { root.wsExpanded = true; wsCollapseTimer.restart(); root.focusWorkspace(Math.max(1, root.lastActiveWs + (wheel.angleDelta.y > 0 ? -1 : 1))) } }
					QsText { anchors.centerIn: parent; visible: !islandWin.hasMedia; text: root.lastActiveWs.toString(); color: root.color4; font.pixelSize: 14; font.bold: true }
					Loader {
						anchors.fill: parent; active: islandWin.hasMedia; visible: islandWin.hasMedia
						sourceComponent: Item {
							QsRing { anchors.fill: parent; pct: root.mediaProg; strokeCol: root.color4 }
							QsAlbumArt { anchors.centerIn: parent; boxSize: 26; radius: 13; iconSize: 13 }
						}
					}
				}
			}

			QsLayerWin {
				id: leftWsWin; modelData: islandWin.modelData
				visible: root.barVisible && !root.screenLocked && leftWsTrans.activeKey !== ""
				WlrLayershell.layer: islandWin.islandOnOverlay ? WlrLayer.Overlay : WlrLayer.Top; WlrLayershell.namespace: "waybar"
				anchors.right: true
				margins.top: 8 - islandWin.pad
				margins.right: Math.max(0, Math.min(islandWin.scrW - islandWin.wsStripW - islandWin.pad * 2, Math.round((islandWin.scrW + islandWin.centerActiveW) / 2) + 10 - islandWin.pad))
				implicitWidth: islandWin.wsStripW + islandWin.pad * 2
				implicitHeight: 40 + islandWin.pad * 2

				QsShadow { target: leftWsPill; targetRadius: leftWsPill.radius }
				Rectangle {
					id: leftWsPill; anchors { fill: parent; margins: islandWin.pad }
					radius: 20; color: root.withAlpha(root.bg, root.panelAlpha); clip: true
					border.width: 1; border.color: root.color4
					opacity: leftWsTrans.isClosingToEmpty ? leftWsTrans.viewOpacity : 1.0
					QsWinHover { id: leftWsHover; track: leftWsWin.visible }
					MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onWheel: wheel => { root.wsExpanded = true; wsCollapseTimer.restart(); root.focusWorkspace(Math.max(1, root.lastActiveWs + (wheel.angleDelta.y > 0 ? -1 : 1))) } }
					QsViewTransition {
						id: leftWsTrans; anchors.fill: parent
						emptyKey: ""; targetKey: (islandWin.liveLeftMode === "ws" && leftMediaTrans.activeKey === "") ? "ws" : ""; instant: root.screenLocked
						slideX: 8; slideY: 0; scaleFrom: 0.96
						RowLayout {
							id: wsRow; anchors.centerIn: parent; spacing: 6
							Repeater {
								model: workspacesModel
								Rectangle {
									id: wsBtn
									required property int idx; required property bool active; required property bool occupied
									property color wsAccent: occupied ? root.color2 : root.color4
									implicitWidth: 26; implicitHeight: 26; radius: 8
									color: active ? root.color4 : (wsMouse.containsMouse ? wsAccent : (occupied ? root.withAlpha(root.color2, 0.25) : root.subtleFill))
									border.width: occupied && !active ? 1 : 0; border.color: root.color2
									Behavior on color { ColorAnimation { duration: root.hoverMs } }
									QsText { anchors.centerIn: parent; text: wsBtn.idx.toString(); color: (wsBtn.active || wsMouse.containsMouse) ? root.bg : (wsBtn.occupied ? root.color2 : root.color8); font.bold: true; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
									MouseArea { id: wsMouse; anchors.fill: parent; enabled: !leftWsTrans.isExiting; hoverEnabled: enabled; onClicked: root.focusWorkspace(wsBtn.idx) }
								}
							}
						}
					}
				}
			}

			QsLayerWin {
				id: leftMediaWin; modelData: islandWin.modelData
				visible: root.barVisible && !root.screenLocked && leftMediaTrans.activeKey !== ""
				WlrLayershell.layer: islandWin.islandOnOverlay ? WlrLayer.Overlay : WlrLayer.Top; WlrLayershell.namespace: "waybar"
				anchors.right: true
				margins.top: 8 - islandWin.pad
				margins.right: Math.max(0, Math.min(islandWin.scrW - 330 - islandWin.pad * 2, Math.round((islandWin.scrW + islandWin.centerActiveW) / 2) + 10 - islandWin.pad))
				implicitWidth: 330 + islandWin.pad * 2
				implicitHeight: 150 + islandWin.pad * 2
				onVisibleChanged: root.mediaCardOpen = visible

				QsShadow { target: leftMediaPill; targetRadius: leftMediaPill.radius }
				Rectangle {
					id: leftMediaPill; anchors { fill: parent; margins: islandWin.pad }
					radius: 20; color: root.withAlpha(root.bg, root.panelAlpha); border.width: 2; border.color: root.color4; clip: true
					opacity: leftMediaTrans.isClosingToEmpty ? leftMediaTrans.viewOpacity : 1.0
					QsWinHover { id: leftMediaHover; track: leftMediaWin.visible }
					MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onWheel: wheel => { root.wsExpanded = true; wsCollapseTimer.restart(); root.focusWorkspace(Math.max(1, root.lastActiveWs + (wheel.angleDelta.y > 0 ? -1 : 1))) } }
					QsViewTransition {
						id: leftMediaTrans; anchors.fill: parent
						emptyKey: ""; targetKey: (islandWin.liveLeftMode === "media" && leftWsTrans.activeKey === "") ? "media" : ""; instant: root.screenLocked
						slideX: 0; slideY: -8; scaleFrom: 0.96
						Loader {
							anchors { fill: parent; margins: 10 }
							active: leftMediaTrans.activeKey === "media"; enabled: !leftMediaTrans.isExiting
							sourceComponent: ColumnLayout {
								spacing: 8
								RowLayout {
									Layout.fillWidth: true; spacing: 10
									QsAlbumArt { boxSize: 64; radius: 12; iconSize: 26 }
									ColumnLayout {
										Layout.fillWidth: true; spacing: 2
										QsText { text: (root.activePlayer && root.activePlayer.trackTitle) ? root.activePlayer.trackTitle : "Media Playing"; font.pixelSize: 14; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
										QsText { text: (root.activePlayer && root.activePlayer.trackArtist) ? root.activePlayer.trackArtist : "Unknown Artist"; color: root.withAlpha(root.fg, 0.8); elide: Text.ElideRight; Layout.fillWidth: true }
										QsText { text: (root.activePlayer && root.activePlayer.identity) ? root.activePlayer.identity : "Player"; color: root.color8; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
									}
								}
								ColumnLayout {
									Layout.fillWidth: true; spacing: 3
									Rectangle { Layout.fillWidth: true; implicitHeight: 5; radius: 3; color: root.subtleFillHover; Rectangle { width: parent.width * root.mediaProg; height: parent.height; radius: 3; color: root.color6 } }
									RowLayout {
										Layout.fillWidth: true
										QsText { text: root.activePlayer ? root.formatSec(root.activePlayer.position) : "0:00"; color: root.color8; font.pixelSize: 10 }
										Item { Layout.fillWidth: true }
										QsText { text: (root.activePlayer && root.activePlayer.length > 0) ? root.formatSec(root.activePlayer.length) : ""; color: root.color8; font.pixelSize: 10 }
									}
								}
								QsMediaControls { Layout.alignment: Qt.AlignHCenter }
							}
						}
					}
				}
			}

			// --- Center Compact Pill Window (Clock & Weather) ---
			QsLayerWin {
				id: centerWin; modelData: islandWin.modelData
				visible: root.barVisible && !root.screenLocked && centerTrans.activeKey === ""
				WlrLayershell.layer: WlrLayer.Top; WlrLayershell.namespace: "waybar"
				margins.top: 8 - islandWin.pad
				implicitWidth: Math.max(40, centerCompactPill.compactW) + islandWin.pad * 2
				implicitHeight: 40 + islandWin.pad * 2
				onVisibleChanged: { if (visible && root.animMs > 0 && !root.screenLocked) centerCompactFadeAnim.restart(); else centerCompactPill.opacity = 1.0 }

				QsShadow { target: centerCompactPill; targetRadius: centerCompactPill.radius }
				Rectangle {
					id: centerCompactPill; anchors { fill: parent; margins: islandWin.pad }
					TextMetrics {
						id: compactClockMetrics
						font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 13; font.bold: true
						text: root.timeStr + root.dateStr + root.weatherShort
					}
					property int compactW: Math.max(120, Math.ceil(Math.max(compactClockMetrics.advanceWidth, compactClockMetrics.boundingRect.width)) + 44 + (notifServer.trackedNotifications.values.length > 0 ? 15 : 0))
					radius: 20; color: root.withAlpha(root.bg, root.panelAlpha); clip: true
					border.width: 1
					border.color: centerCompactHover.hovered ? root.color4 : root.withAlpha(root.color4, 0.6)
					Behavior on border.color { ColorAnimation { duration: root.hoverMs } }
					NumberAnimation { id: centerCompactFadeAnim; target: centerCompactPill; property: "opacity"; from: 0.45; to: 1.0; duration: Math.round(root.animMs * 0.55); easing.type: Easing.OutCubic }
					QsWinHover {
						id: centerCompactHover; track: centerWin.visible
						onHoveredChanged: {
							if (hovered && root.centerMode === "none" && !islandWin.hoverPreviewReady) hoverPreviewTimer.restart()
							else if (!hovered) hoverPreviewTimer.stop()
						}
					}
					Rectangle {
						anchors { fill: parent; margins: 4 } radius: 14
						color: compactClockMouse.containsMouse ? root.subtleFillHover : "transparent"
						Behavior on color { ColorAnimation { duration: root.hoverMs } }
						RowLayout {
							id: compactClockRow; anchors.centerIn: parent; spacing: 8
							Rectangle { visible: notifServer.trackedNotifications.values.length > 0; implicitWidth: 7; implicitHeight: 7; radius: 4; color: root.color2 }
							QsText { text: root.timeStr; font.pixelSize: 13; font.bold: true }
							QsText { text: root.dateStr; color: root.color4; font.pixelSize: 13; font.bold: true }
							QsText { text: root.weatherShort; font.pixelSize: 13; font.bold: true }
						}
						MouseArea {
							id: compactClockMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
							onClicked: mouse => {
								root.activeScreen = islandWin.modelData
								if (mouse.button === Qt.RightButton) root.setPanel("system", true)
								else if (mouse.button === Qt.MiddleButton) root.setPanel("launcher", true)
								else root.setPanel("calendar", true)
							}
						}
					}
				}
			}

			// --- Center Expanded Panel Window (Launcher, Calendar, Overview & Control Center - Fixed 380px Width) ---
			QsLayerWin {
				id: centerPanelWin; modelData: islandWin.modelData
				visible: root.barVisible && !root.screenLocked && centerTrans.activeKey !== ""
				WlrLayershell.layer: islandWin.islandOnOverlay ? WlrLayer.Overlay : WlrLayer.Top; WlrLayershell.namespace: "waybar"
				WlrLayershell.keyboardFocus: ((root.centerMode === "launcher" || root.hasTextPrompt) && islandWin.isFocusTarget) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
				margins.top: 8 - islandWin.pad
				implicitWidth: 380 + islandWin.pad * 2
				implicitHeight: Math.max(40, Math.round(centerPill.targetH)) + islandWin.pad * 2
				onVisibleChanged: { if (visible && islandWin.isFocusTarget && (root.centerMode === "launcher" || root.hasTextPrompt)) focusTimer1.restart() }

				QsShadow { target: centerPill; targetRadius: centerPill.radius }
				Rectangle {
					id: centerPill; anchors { fill: parent; margins: islandWin.pad }
					property string targetKey: islandWin.centerTargetKey
					property string expandedKey: centerTrans.activeKey
					property bool isCalOpen: expandedKey === "cal" && (islandWin.liveCalOpen || (centerTrans.isExiting && islandWin.lastWasCal))
					property bool isHoverPreview: expandedKey === "cal" && !isCalOpen
					property bool isSysOpen: expandedKey === "system"
					property bool isLauncherOpen: expandedKey === "launcher"
					property bool isOverviewOpen: expandedKey === "overview"
					property bool isCalOrPrev: expandedKey === "cal"
					property string shownSysSub: (isSysOpen && panelLoader.item && panelLoader.item.shownSub !== undefined) ? panelLoader.item.shownSub : ""
					property string shownCalSub: (isCalOpen && panelLoader.item && panelLoader.item.shownSub !== undefined) ? panelLoader.item.shownSub : ""
					property real targetH: (isLauncherOpen || isOverviewOpen) ? 392 : (expandedKey !== "" ? Math.max(40, panelLoader.item ? panelLoader.item.contentH : 260) : 40)
					onIsHoverPreviewChanged: root.hoverPreviewActive = isHoverPreview
					onIsLauncherOpenChanged: { if (islandWin.isFocusTarget) root.keepLauncherModel = isLauncherOpen }
					radius: 20; color: root.withAlpha(root.bg, root.panelAlpha); clip: true
					border.width: (isCalOpen || isSysOpen || isLauncherOpen || isOverviewOpen) ? 2 : 1.5
					border.color: root.color4
					opacity: centerTrans.isClosingToEmpty ? centerTrans.viewOpacity : 1.0
					QsWinHover { id: centerPanelHover; track: centerPanelWin.visible }
					MouseArea {
						anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
						onClicked: mouse => {
							if (root.hasTextPrompt) { root.weatherLocPrompt = false; root.eventInputActive = false; root.wifiPromptSsid = ""; return }
							if (mouse.button === Qt.RightButton && centerPill.isCalOrPrev) root.setPanel("system")
						}
					}

					// Top Header Bar
					Item {
						id: topPillBar; visible: !centerPill.isOverviewOpen; anchors { top: parent.top; left: parent.left; right: parent.right } height: 40
						RowLayout {
							visible: centerPill.isLauncherOpen; anchors { fill: parent; leftMargin: 14; rightMargin: 14 } spacing: 8
							QsText { text: "󰍉"; color: root.color4; font.pixelSize: 15 }
							TextInput {
								id: launcherSearchInput; Layout.fillWidth: true; color: root.fg; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 13; font.bold: true; clip: true
								onTextChanged: { root.searchQuery = text; root.selectedAppIndex = 0 }
								Keys.onDownPressed: { if (root.selectedAppIndex < root.filteredApps.length - 1) root.selectedAppIndex++ }
								Keys.onUpPressed: { if (root.selectedAppIndex > 0) root.selectedAppIndex-- }
								Keys.onEscapePressed: root.setPanel("none")
								Keys.onReturnPressed: { if (root.filteredApps.length > 0) root.launchApp(root.filteredApps[root.selectedAppIndex]) }
							}
						}
						Rectangle { visible: centerPill.isLauncherOpen; anchors { bottom: parent.bottom; left: parent.left; right: parent.right; leftMargin: 12; rightMargin: 12 } height: 1; color: root.subtleFill }
						RowLayout {
							visible: !centerPill.isLauncherOpen && (!centerPill.isSysOpen || centerPill.shownSysSub === "")
							anchors { fill: parent; leftMargin: centerPill.isCalOpen ? 8 : 4; rightMargin: centerPill.isCalOpen ? 8 : 4 } spacing: 4
							QsChip {
								visible: centerPill.isCalOpen; text: "‹"; bgCol: "transparent"; implicitWidth: 24; implicitHeight: 24; fontSize: 16
								onChipClicked: btn => { if (btn === Qt.RightButton) root.setPanel("system"); else if (root.calSubmenu === "day") root.shiftSelectedDay(-1); else root.shiftMonth(-1) }
							}
							Rectangle {
								Layout.fillWidth: true; Layout.fillHeight: true; Layout.topMargin: 4; Layout.bottomMargin: 4; radius: 14
								color: hdrClockMouse.containsMouse ? root.subtleFillHover : "transparent"
								Behavior on color { ColorAnimation { duration: root.hoverMs } }
								RowLayout {
									id: panelClockRow; anchors.centerIn: parent; spacing: 8
									Rectangle { visible: notifServer.trackedNotifications.values.length > 0; implicitWidth: 7; implicitHeight: 7; radius: 4; color: root.color2 }
									QsText { text: root.timeStr; font.pixelSize: 13; font.bold: true }
									QsText {
										color: root.color4; font.pixelSize: 13; font.bold: true
										text: !centerPill.isCalOrPrev ? root.dateStr : (centerPill.shownCalSub === "day" ? root.fmtLongDate(root.selectedDateIso) : (root.hoveredDateIso !== "" ? root.fmtLongDate(root.hoveredDateIso) : ((root.calMonth === sysClock.date.getMonth() && root.calYear === sysClock.date.getFullYear()) ? root.fmtLongDate(root.todayIso) : Qt.formatDate(new Date(root.calYear, root.calMonth, 1), "MMMM yyyy"))))
									}
									QsText {
										font.pixelSize: 13; font.bold: true
										text: !centerPill.isCalOrPrev ? root.weatherShort : root.dayWeatherBadge(centerPill.shownCalSub === "day" ? root.selectedDateIso : (root.hoveredDateIso !== "" ? root.hoveredDateIso : root.todayIso), root.weatherDays)
									}
								}
								MouseArea {
									id: hdrClockMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
									onClicked: mouse => {
										root.activeScreen = islandWin.modelData
										if (mouse.button === Qt.RightButton) root.setPanel("system", true)
										else if (mouse.button === Qt.MiddleButton) root.setPanel("launcher", true)
										else if (centerPill.isHoverPreview) root.setPanel("calendar")
										else if (centerPill.isCalOpen && root.calSubmenu === "day") { root.calSubmenu = ""; root.weatherLocPrompt = false; root.eventInputActive = false }
										else root.setPanel("calendar", true)
									}
								}
							}
							QsChip {
								visible: centerPill.isCalOpen; text: "›"; bgCol: "transparent"; implicitWidth: 24; implicitHeight: 24; fontSize: 16
								onChipClicked: btn => { if (btn === Qt.RightButton) root.setPanel("system"); else if (root.calSubmenu === "day") root.shiftSelectedDay(1); else root.shiftMonth(1) }
							}
						}
						Item {
							visible: !centerPill.isLauncherOpen && centerPill.isSysOpen && centerPill.shownSysSub !== ""
							anchors.fill: parent
							QsChip { anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter } text: "‹"; bgCol: "transparent"; implicitWidth: 24; implicitHeight: 24; fontSize: 16; onChipClicked: root.openSubmenu("") }
							QsText { anchors.centerIn: parent; font.pixelSize: 13; font.bold: true; text: ({ "net": "Network", "bt": "Bluetooth", "tray": "System Tray Apps", "battery": root.hasBattery ? "Battery & Power" : "Power Settings", "appearance": "Appearance", "sound": "Audio Output", "mic": "Audio Input", "display": "Display", "rec": "Screen Recorder", "cpu": "System Info", "power": "Power Menu" })[centerPill.shownSysSub] || "" }
							QsChip { visible: centerPill.shownSysSub === "rec"; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } implicitHeight: 24; fontSize: 11; solidAccent: true; bgCol: root.isRecording ? root.color1 : root.color4; textCol: root.bg; text: root.isRecording ? "󰓛 Stop" : "󰻂 Start"; onChipClicked: root.toggleRecording() }
							QsChip { visible: centerPill.shownSysSub === "power"; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } implicitHeight: 24; fontSize: 11; solidAccent: true; bgCol: root.color1; textCol: root.bg; text: "󰐥 Poweroff"; onChipClicked: root.execPower("poweroff") }
						}
					}

					// Lazy-Loaded Animated Panel Content Container
					QsViewTransition {
						id: centerTrans
						anchors { top: centerPill.isOverviewOpen ? parent.top : topPillBar.bottom; bottom: parent.bottom; left: parent.left; right: parent.right }
						emptyKey: ""; targetKey: centerPill.targetKey; instant: root.screenLocked
						slideY: -10; scaleFrom: 0.97
						onSettled: k => {
							if (k === "" && root.centerMode === "none") {
								root.sysSubmenu = ""; root.calSubmenu = ""
								let d = new Date()
								if (root.calMonth !== d.getMonth() || root.calYear !== d.getFullYear()) { root.calMonth = d.getMonth(); root.calYear = d.getFullYear(); root.selectedDateIso = root.todayIso; root.updateCalendar() }
							}
						}
						Loader {
							id: panelLoader; anchors.fill: parent
							sourceComponent: centerPill.expandedKey === "launcher" ? launcherPanelComp : (centerPill.expandedKey === "overview" ? overviewPanelComp : (centerPill.expandedKey === "cal" ? calPanelComp : (centerPill.expandedKey === "system" ? sysPanelComp : null)))
						}
					}

					Component {
						id: launcherPanelComp
						ListView {
							readonly property real contentH: 392
							anchors { fill: parent; margins: 10; topMargin: 6 }
							clip: true; spacing: 4; model: root.filteredApps; currentIndex: root.selectedAppIndex
							onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
							QsText { anchors.centerIn: parent; visible: root.filteredApps.length === 0; text: "No matching applications"; color: root.color8 }
							delegate: Rectangle {
								required property var modelData; required property int index
								width: ListView.view.width; height: 46; radius: 10; property bool isSel: index === root.selectedAppIndex
								color: isSel ? root.subtleFillHover : (appMouse.containsMouse ? root.subtleFill : "transparent")
								Rectangle { visible: parent.isSel; width: 3.5; height: 22; radius: 2; anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter } color: root.color6 }
								RowLayout {
									anchors { fill: parent; leftMargin: 13; rightMargin: 10 } spacing: 10
									Rectangle { implicitWidth: 32; implicitHeight: 32; radius: 8; color: root.subtleFill; IconImage { anchors.centerIn: parent; implicitSize: 22; source: Quickshell.iconPath(modelData.icon, true) } }
									ColumnLayout {
										Layout.fillWidth: true; spacing: 1
										QsText { text: modelData.name; font.pixelSize: 13; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
										QsText { visible: text !== ""; text: modelData.genericName || modelData.comment || ""; color: root.color8; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
									}
								}
								MouseArea { id: appMouse; anchors.fill: parent; hoverEnabled: true; onEntered: root.selectedAppIndex = index; onClicked: root.launchApp(modelData) }
							}
						}
					}

					Component {
						id: overviewPanelComp
						ColumnLayout {
							readonly property real contentH: 392
							anchors { fill: parent; margins: 10 } spacing: 8
							RowLayout {
								Layout.fillWidth: true
								QsText { text: "󰕰  Workspace Windows Overview"; color: root.color4; font.pixelSize: 13; font.bold: true; Layout.fillWidth: true }
								QsText { text: root.overviewWindows.length + " open"; color: root.color8; font.pixelSize: 11 }
							}
							ListView {
								Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6; model: root.overviewWindows
								QsText { anchors.centerIn: parent; visible: root.overviewWindows.length === 0; text: "No open windows in workspaces"; color: root.color8 }
								delegate: QsTile {
									required property var modelData; width: ListView.view.width; implicitHeight: 46; radius: 12
									icon: modelData.ws; active: true; title: modelData.title || modelData.app; sub: modelData.app; subCol: root.color8
									onTileClicked: { root.setPanel("none"); root.runCmd(root.isHyprland ? ("hyprctl dispatch focuswindow address:" + modelData.id) : ("niri msg action focus-window --id " + modelData.id)) }
								}
							}
						}
					}

					Component {
						id: calPanelComp
						Item {
							id: calContainer
							readonly property string shownSub: calSubTrans.activeKey
							readonly property real contentH: (centerPill.isCalOpen ? calCardCol.implicitHeight : calPreviewBox.implicitHeight) + 52
							function focusPrompt() { if (daySubLoader.item) daySubLoader.item.focusPrompt() }
							QsViewTransition {
								id: calSubTrans
								anchors { fill: parent; leftMargin: 10; rightMargin: 10; topMargin: 2 }
								emptyKey: "__none__"; targetKey: root.calSubmenu
								slideX: root.cfgSubmenuAnimStyle === "slide" ? (root.calSubmenu !== "" ? root.cfgSubmenuSlidePx : -root.cfgSubmenuSlidePx) : 0
								slideY: root.cfgSubmenuAnimStyle === "slide" ? 0 : -6
								scaleFrom: 0.98; openMs: root.subAnimMs; closeMs: root.subCloseMs
								ColumnLayout {
									id: calCardCol
									anchors { top: parent.top; left: parent.left; right: parent.right } spacing: 8

								QsCard {
									id: calPreviewBox; visible: calSubTrans.activeKey === ""; implicitHeight: calInnerCol.implicitHeight + 8
									hovered: centerPill.isHoverPreview && calPrevMouse.containsMouse
									ColumnLayout {
										id: calInnerCol; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 4 } spacing: 6
										GridLayout {
											Layout.fillWidth: true; columns: 7; rowSpacing: 4; columnSpacing: 4
											Repeater { model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]; QsText { required property string modelData; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: modelData; color: root.color8; font.pixelSize: 11; font.bold: true } }
											Repeater {
												model: root.calendarDays
												Rectangle {
													id: dayCell; required property var modelData
													property bool hasEv: modelData.iso !== "" && root.calEvents[modelData.iso] !== undefined && root.calEvents[modelData.iso].length > 0
													property bool isHov: modelData.day !== "" && dayMouse.containsMouse
													Layout.fillWidth: true; implicitHeight: 28; radius: 7
													color: modelData.today ? (isHov ? root.withAlpha(root.color4, 0.22) : root.color4) : (isHov ? root.color4 : "transparent")
													border.width: (modelData.today && isHov) ? 1.5 : 0; border.color: root.color4
													Behavior on color { enabled: centerPill.isCalOpen && root.hoverMs > 0; ColorAnimation { duration: root.hoverMs } }
													QsText { anchors { centerIn: parent; verticalCenterOffset: dayCell.hasEv ? -2 : 0 } text: modelData.day; color: modelData.today ? (dayCell.isHov ? root.color4 : root.bg) : (dayCell.isHov ? root.bg : root.fg); font.bold: modelData.today || dayCell.isHov; Behavior on color { enabled: centerPill.isCalOpen && root.hoverMs > 0; ColorAnimation { duration: root.hoverMs } } }
													Rectangle { visible: dayCell.hasEv; width: 4; height: 4; radius: 2; anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 3 } color: (modelData.today && !dayCell.isHov) || (!modelData.today && dayCell.isHov) ? root.bg : root.color5 }
													MouseArea {
														id: dayMouse; anchors.fill: parent; enabled: centerPill.isCalOpen && modelData.day !== ""; hoverEnabled: enabled; acceptedButtons: Qt.LeftButton | Qt.RightButton
														onContainsMouseChanged: { if (containsMouse) root.hoveredDateIso = modelData.iso; else if (root.hoveredDateIso === modelData.iso) root.hoveredDateIso = "" }
														onClicked: mouse => { if (mouse.button === Qt.RightButton) root.setPanel("system"); else root.openDayView(modelData.iso) }
													}
												}
											}
										}
									}
									MouseArea { id: calPrevMouse; anchors.fill: parent; visible: centerPill.isHoverPreview; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onClicked: mouse => { if (mouse.button === Qt.LeftButton) root.setPanel("calendar"); else if (mouse.button === Qt.RightButton) root.setPanel("system"); else if (mouse.button === Qt.MiddleButton) root.setPanel("launcher", true) } }
								}

								Loader {
									Layout.fillWidth: true; visible: active; Layout.preferredHeight: item ? item.implicitHeight : 0
									active: centerPill.isCalOpen && calSubTrans.activeKey === "" && notifServer.trackedNotifications.values.length > 0
									sourceComponent: Component {
								ColumnLayout {
									visible: centerPill.isCalOpen && calSubTrans.activeKey === "" && notifServer.trackedNotifications.values.length > 0
									Layout.fillWidth: true; spacing: 6
									RowLayout {
										Layout.fillWidth: true
										QsText { text: "Notifications (" + notifServer.trackedNotifications.values.length + ")"; font.bold: true; Layout.fillWidth: true }
										QsChip { text: "Clear all"; textCol: root.color4; onChipClicked: btn => { if (btn === Qt.RightButton) root.setPanel("system"); else { let l = notifServer.trackedNotifications.values; for (let i = l.length - 1; i >= 0; i--) l[i].dismiss(); root.popupNotifications = [] } } }
									}
									ListView {
										Layout.fillWidth: true; implicitHeight: Math.min(170, Math.max(54, contentHeight)); clip: true; spacing: 6; model: notifServer.trackedNotifications
										delegate: QsCard {
											required property var modelData; width: ListView.view.width; height: 54; radius: 12
											RowLayout {
												anchors.fill: parent; anchors.margins: 8
												ColumnLayout {
													Layout.fillWidth: true; spacing: 2
													QsText { text: modelData.summary || "Notification"; color: root.color4; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
													QsText { text: modelData.body || ""; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
												}
												QsChip { text: "✕"; implicitWidth: 22; implicitHeight: 22; fontSize: 11; boldText: false; textCol: root.color1; onChipClicked: modelData.dismiss() }
											}
										}
									}
								}
									}
								}

								Loader {
									id: daySubLoader; Layout.fillWidth: true; visible: active; Layout.preferredHeight: item ? item.implicitHeight : 0
									active: centerPill.isCalOpen && calSubTrans.activeKey === "day"
									sourceComponent: Component {
								// Day Submenu (Appointments + Location + Weather Info + Weekly Forecast)
								ColumnLayout {
									id: daySubCol; visible: centerPill.isCalOpen && calSubTrans.activeKey === "day"
									Layout.fillWidth: true; spacing: 8
									property bool isToday: root.selectedDateIso === root.todayIso
									property var dayData: root.weatherDays[root.selectedDateIso] || null
									property var dayEvs: root.calEvents[root.selectedDateIso] || []
									property var nextDays: root.upcomingDays(root.selectedDateIso, root.weatherDays)
									function focusPrompt() {
										if (root.weatherLocPrompt) locInlineInput.focusInput()
										else if (root.eventInputActive && !eventAddInput.activeFocus) eventAddInput.forceActiveFocus()
									}
									Connections {
										target: root
										function onEventInputActiveChanged() { if (!root.eventInputActive) eventAddInput.text = "" }
										function onSelectedDateIsoChanged() { eventAddInput.text = "" }
									}

									QsCard {
										implicitHeight: evInnerCol.implicitHeight + 14
										hovered: !root.eventInputActive && evAddMouse.containsMouse
										border.color: root.eventInputActive ? root.color4 : (hovered ? root.withAlpha(root.color4, 0.55) : root.cardBorderCol)
										MouseArea { anchors.fill: parent }
										ColumnLayout {
											id: evInnerCol; anchors { top: parent.top; left: parent.left; right: parent.right; margins: 7 } spacing: 5
											ListView {
												visible: daySubCol.dayEvs.length > 0; Layout.fillWidth: true; implicitHeight: Math.min(80, contentHeight); clip: true; spacing: 4; model: daySubCol.dayEvs
												delegate: Rectangle {
													required property string modelData; required property int index
													width: ListView.view.width; height: 24; radius: 7; color: root.subtleFill
													RowLayout {
														anchors { fill: parent; leftMargin: 8; rightMargin: 4 } spacing: 6
														Rectangle { implicitWidth: 5; implicitHeight: 5; radius: 3; color: root.color5 }
														QsText { text: modelData; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
														QsChip { text: "✕"; implicitWidth: 18; implicitHeight: 18; fontSize: 9; boldText: false; bgCol: "transparent"; textCol: root.color1; onChipClicked: root.removeCalEvent(root.selectedDateIso, index) }
													}
												}
											}
											RowLayout {
												Layout.fillWidth: true; spacing: 6
												QsText { text: "󰃭"; color: root.color5; font.pixelSize: 14 }
												Item {
													Layout.fillWidth: true; implicitHeight: 24
													QsText { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; visible: eventAddInput.text === ""; text: "Add appointment..."; color: root.color8; font.pixelSize: 11; elide: Text.ElideRight }
													TextInput {
														id: eventAddInput; anchors.fill: parent; verticalAlignment: Text.AlignVCenter; color: root.fg; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11; clip: true
														Keys.onEscapePressed: { text = ""; root.eventInputActive = false }
														onAccepted: { root.addCalEvent(root.selectedDateIso, text); text = ""; root.eventInputActive = false }
													}
													MouseArea { id: evAddMouse; anchors.fill: parent; visible: !root.eventInputActive; hoverEnabled: true; onClicked: { root.weatherLocPrompt = false; root.eventInputActive = true } }
												}
												QsChip { text: "+"; implicitWidth: 22; implicitHeight: 22; fontSize: 13; solidAccent: eventAddInput.text.trim() !== ""; bgCol: eventAddInput.text.trim() !== "" ? root.color4 : root.subtleFill; textCol: eventAddInput.text.trim() !== "" ? root.bg : root.color4; onChipClicked: { if (eventAddInput.text.trim() !== "") { root.addCalEvent(root.selectedDateIso, eventAddInput.text); eventAddInput.text = ""; root.eventInputActive = false } else { root.weatherLocPrompt = false; root.eventInputActive = true } } }
											}
										}
									}

									QsInlineInput {
										id: locInlineInput
										displayText: root.weatherLoading ? "Updating location..." : root.weatherFullLoc; placeholder: "City name or leave empty for localizing"
										editing: root.weatherLocPrompt
										onEditRequested: { root.eventInputActive = false; root.weatherLocPrompt = true }
										onCancelled: root.weatherLocPrompt = false
										onSubmitted: val => root.applyWeatherLoc(val)
									}

									QsCard {
										implicitHeight: wInfoCol.implicitHeight + 16
										ColumnLayout {
											id: wInfoCol; anchors { top: parent.top; left: parent.left; right: parent.right; margins: 8 } spacing: 8
											RowLayout {
												Layout.fillWidth: true; spacing: 10
												QsIconBox {
													boxSize: 38; iconSize: 19; hovered: wRefMouse.containsMouse
													icon: daySubCol.dayData ? (daySubCol.isToday ? root.weatherCurrent.icon : daySubCol.dayData.icon) : "󰖕"
													baseBg: root.withAlpha(root.color4, 0.2); baseFg: root.color4; accentCol: root.color4
													MouseArea { id: wRefMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { root.weatherLoading = true; root.fetchWeather("") } }
												}
												ColumnLayout {
													Layout.fillWidth: true; spacing: 1
													QsText {
														font.pixelSize: 13; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true
														text: !daySubCol.dayData ? (daySubCol.isToday && root.weatherShort.includes("--") ? "Fetching weather..." : "Forecast unavailable") : (daySubCol.isToday ? (root.weatherCurrent.cond + "  •  " + root.weatherCurrent.temp) : (daySubCol.dayData.cond + "  •  " + daySubCol.dayData.max + " / " + daySubCol.dayData.min))
													}
													QsText {
														color: root.color8; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true
														text: !daySubCol.dayData ? "Forecast available for today and the next 13 days" : (daySubCol.isToday ? ("Feels " + root.weatherCurrent.feels + "  •  " + daySubCol.dayData.min + " / " + daySubCol.dayData.max) : ("Feels " + daySubCol.dayData.fmin + " / " + daySubCol.dayData.fmax))
													}
												}
											}
											GridLayout {
												visible: daySubCol.dayData !== null; Layout.fillWidth: true; columns: 2; uniformCellWidths: true; rowSpacing: 6; columnSpacing: 6
												Repeater {
													model: !daySubCol.dayData ? [] : (daySubCol.isToday ? [
														{ "i": "󰖝", "v": root.weatherCurrent.wind, "l": "Wind" },
														{ "i": "󰖎", "v": root.weatherCurrent.hum, "l": "Humidity" },
														{ "i": "󰖗", "v": root.weatherCurrent.precip, "l": "Precip / UV" },
														{ "i": "󰥔", "v": root.weatherCurrent.press, "l": "Pressure" }
													] : [
														{ "i": "󰖝", "v": daySubCol.dayData.wind, "l": "Wind max" },
														{ "i": "󰖗", "v": daySubCol.dayData.rain, "l": "Precip" },
														{ "i": "󰖙", "v": daySubCol.dayData.uv, "l": "UV max" },
														{ "i": "󰖜", "v": daySubCol.dayData.sun, "l": "Sun" }
													])
													Rectangle {
														required property var modelData; Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 36; radius: 10; color: root.subtleFill
														RowLayout {
															anchors { fill: parent; leftMargin: 8; rightMargin: 8 } spacing: 7
															QsText { text: modelData.i; color: root.color4; font.pixelSize: 14 }
															ColumnLayout {
																Layout.fillWidth: true; spacing: 0
																QsText { text: modelData.v; font.pixelSize: 10; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
																QsText { text: modelData.l; color: root.color8; font.pixelSize: 9; elide: Text.ElideRight; Layout.fillWidth: true }
															}
														}
													}
												}
											}
										}
										MouseArea { anchors.fill: parent; enabled: root.weatherLocPrompt || root.eventInputActive; onClicked: { root.weatherLocPrompt = false; root.eventInputActive = false } }
									}

									QsCard {
										visible: daySubCol.nextDays.length > 0; implicitHeight: 86
										RowLayout {
											anchors { fill: parent; margins: 6 } spacing: 4
											Repeater {
												model: daySubCol.nextDays
												Rectangle {
													required property var modelData; Layout.fillWidth: true; Layout.fillHeight: true; radius: 10
													color: fDayMouse.containsMouse ? root.color4 : root.subtleFill
													Behavior on color { ColorAnimation { duration: root.hoverMs } }
													ColumnLayout {
														anchors.centerIn: parent; spacing: 2
														QsText { Layout.alignment: Qt.AlignHCenter; text: modelData.label; color: fDayMouse.containsMouse ? root.bg : root.color8; font.pixelSize: 9; font.bold: true }
														QsText { Layout.alignment: Qt.AlignHCenter; text: modelData.icon; color: fDayMouse.containsMouse ? root.bg : root.color4; font.pixelSize: 16 }
														QsText { Layout.alignment: Qt.AlignHCenter; text: modelData.max; color: fDayMouse.containsMouse ? root.bg : root.fg; font.pixelSize: 10; font.bold: true }
														QsText { Layout.alignment: Qt.AlignHCenter; text: modelData.min; color: fDayMouse.containsMouse ? root.withAlpha(root.bg, 0.8) : root.color8; font.pixelSize: 9 }
													}
													MouseArea {
														id: fDayMouse; anchors.fill: parent; hoverEnabled: true
														onClicked: { if (root.weatherLocPrompt || root.eventInputActive) { root.weatherLocPrompt = false; root.eventInputActive = false; return } root.openDayView(modelData.iso) }
													}
												}
											}
										}
									}
								}
									}
								}
								}
							}
						}
					}

					Component {
						id: sysPanelComp
						Item {
							id: sysContainer
							readonly property string shownSub: sysTrans.activeKey
							readonly property real contentH: (sysSubLoader.item ? sysSubLoader.item.implicitHeight : 200) + 52
							function focusPrompt() { if (sysSubLoader.item && sysSubLoader.item.focusPrompt) sysSubLoader.item.focusPrompt() }
							QsViewTransition {
								id: sysTrans
								anchors { fill: parent; leftMargin: 10; rightMargin: 10; topMargin: 2 }
								emptyKey: "__none__"; targetKey: root.sysSubmenu
								slideX: root.cfgSubmenuAnimStyle === "slide" ? (root.sysSubmenu !== "" ? root.cfgSubmenuSlidePx : -root.cfgSubmenuSlidePx) : 0
								slideY: root.cfgSubmenuAnimStyle === "slide" ? 0 : -6
								scaleFrom: 0.98; openMs: root.subAnimMs; closeMs: root.subCloseMs
								Loader {
									id: sysSubLoader
									anchors { top: parent.top; left: parent.left; right: parent.right }
									sourceComponent: {
										switch (sysTrans.activeKey) {
											case "":           return sysMainComp
											case "appearance": return sysAppearanceComp
											case "battery":    return sysBatteryComp
											case "rec":        return sysRecComp
											case "cpu":        return sysCpuComp
											case "sound":
											case "mic":        return sysAudioComp
											case "display":    return sysDisplayComp
											case "tray":       return sysTrayComp
											case "net":
											case "bt":         return sysWirelessComp
											case "power":      return sysPowerComp
											default:           return sysMainComp
										}
									}
								}
							}
							Component {
								id: sysMainComp
								ColumnLayout {
									spacing: 6
								// QuickTiles Grid
								GridLayout {
									visible: sysTrans.activeKey === ""; Layout.fillWidth: true; columns: 2; uniformCellWidths: true; rowSpacing: 8; columnSpacing: 8
									Repeater {
										model: sysTrans.activeKey === "" ? [
											{ "key": "net", "title": "Network", "icon": root.ethConnected ? "󰈀" : (root.wifiEnabled ? "󰤨" : "󰤭"), "sub": root.netName, "act": root.ethConnected || (root.wifiEnabled && root.netName !== "Offline"), "col": root.color4, "scol": root.color8 },
											{ "key": "bt", "title": "Bluetooth", "icon": "", "sub": root.btName, "act": root.btEnabled, "col": root.color4, "scol": root.color8 },
											{ "key": "tray", "title": "App Tray", "icon": SystemTray.items.values.length.toString(), "sub": SystemTray.items.values.length > 0 ? (SystemTray.items.values.length + " active") : "Empty", "act": SystemTray.items.values.length > 0, "col": root.color4, "scol": root.color8 },
											{ "key": "battery", "title": root.hasBattery ? "Battery" : "Power", "icon": root.hasBattery ? (root.batCharging ? "󰂄" : (root.onBattery ? "󰁹" : "󰚥")) : "󰚥", "sub": root.hasBattery ? (root.batPct + "% • " + (root.batCharging ? "Charging" : (root.onBattery ? root.pwrProfileLabel(root.pwrCfg.bat.profile) : "AC • " + root.pwrProfileLabel(root.pwrCfg.ac.profile)))) : (root.pwrProfileLabel(root.pwrCfg.ac.profile) + " • AC"), "act": true, "col": root.withAlpha(root.color2, 0.25), "scol": root.color2 }
										] : []
										QsTile {
											required property var modelData; Layout.preferredWidth: 1; implicitHeight: 54; splitIconClick: modelData.key === "net" || modelData.key === "bt"
											icon: modelData.icon; title: modelData.title; sub: modelData.sub; active: modelData.act; accentCol: modelData.col; subCol: modelData.scol
											iconFg: modelData.key === "battery" ? root.color2 : (modelData.act ? root.bg : root.fg)
											onTileClicked: { if (modelData.key === "net" && root.hasWifiHw && root.wifiEnabled) root.runCmd("nmcli dev wifi rescan 2>/dev/null || true"); root.openSubmenu(modelData.key) }
											onIconClicked: btn => { if (btn === Qt.RightButton) root.openSubmenu(modelData.key); else if (modelData.key === "net") root.togglePrimaryNetwork(); else root.toggleBluetooth() }
										}
									}
								}

								// Recorder, Screenshot, Appearance, System Info & Power Row
								RowLayout {
									visible: sysTrans.activeKey === ""; Layout.fillWidth: true; spacing: 8
									QsCard {
										implicitHeight: 48
										hovered: recCardMouse.containsMouse || recBtnMouse.containsMouse || shotMouse.containsMouse
										MouseArea { id: recCardMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: root.openSubmenu("rec") }
										RowLayout {
											anchors.fill: parent; anchors.margins: 7; spacing: 7
											Rectangle {
												Layout.fillWidth: true; implicitHeight: 34; radius: 10
												color: root.isRecording ? (recBtnMouse.containsMouse ? root.withAlpha(root.color1, 0.20) : root.color1) : (recBtnMouse.containsMouse ? root.color1 : root.subtleFill)
												border.width: (root.isRecording && recBtnMouse.containsMouse) ? 1 : 0; border.color: root.color1
												Behavior on color { ColorAnimation { duration: root.hoverMs } }
												RowLayout { anchors.centerIn: parent; spacing: 6; QsText { text: root.isRecording ? "󰓛" : "󰻂"; color: root.isRecording ? (recBtnMouse.containsMouse ? root.color1 : root.bg) : (recBtnMouse.containsMouse ? root.bg : root.color1); font.pixelSize: 15 } QsText { text: root.isRecording ? ("Stop • " + root.formatSec(root.recSeconds)) : "Record Screen"; color: root.isRecording ? (recBtnMouse.containsMouse ? root.color1 : root.bg) : (recBtnMouse.containsMouse ? root.bg : root.fg); font.pixelSize: 11; font.bold: true } }
												MouseArea { id: recBtnMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => { if (mouse.button === Qt.RightButton) root.openSubmenu("rec"); else root.toggleRecording() } }
											}
											QsIconBox {
												icon: "󰄄"; baseFg: root.color4; accentCol: root.color4; hovered: shotMouse.containsMouse
												MouseArea { id: shotMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => { if (mouse.button === Qt.RightButton) root.openSubmenu("rec"); else { root.setPanel("none"); root.runCmd("sleep 0.2; grim -g \"$(slurp)\" - | swappy -f -") } } }
											}
										}
									}
									QsCard {
										Layout.fillWidth: false; implicitWidth: 130; implicitHeight: 48
										hovered: sysPwrWrapHover.hovered
										HoverHandler { id: sysPwrWrapHover }
										RowLayout {
											anchors.fill: parent; anchors.margins: 7; spacing: 7
											Repeater {
												model: [{ "icon": "󰏘", "col": root.color5, "act": "appearance" }, { "icon": "󰻠", "col": root.color4, "act": "cpu" }, { "icon": "󰐥", "col": root.color1, "act": "power" }]
												QsIconBox {
													required property var modelData
													icon: modelData.icon; baseFg: modelData.col; accentCol: modelData.col; hovered: sysPwrMouse.containsMouse
													MouseArea { id: sysPwrMouse; anchors.fill: parent; hoverEnabled: true; onClicked: root.openSubmenu(modelData.act) }
												}
											}
										}
									}
								}

								// Display, Sound & Mic Sliders
								Repeater {
									model: ["display", "sound", "mic"]
									QsBar {
										required property string modelData; interactive: true
										visible: sysTrans.activeKey === "" || (modelData !== "display" && sysTrans.activeKey === modelData)
										property bool isMuted: modelData === "sound" ? root.outMuted : (modelData === "mic" ? root.micMuted : false)
										property bool isNight: modelData === "display" && root.nightLightOn
										pct: modelData === "display" ? root.brightnessPct : (modelData === "sound" ? root.outVolPct : root.micVolPct)
										icon: modelData === "display" ? (isNight ? "󰖔" : "󰃠") : (modelData === "sound" ? (isMuted ? "󰖁" : (root.isHeadphones ? "󰋋" : "󰕾")) : (isMuted ? "󰍭" : (root.isHeadsetMic ? "󰋎" : "󰍬")))
										label: modelData === "display" ? (isNight ? "Display • Night Light" : "Display") : (modelData === "sound" ? "Sound" : "Mic")
										rightText: isMuted ? "Mute" : (pct + "%"); accentCol: isMuted ? root.color8 : root.color4
										iconBg: isMuted ? root.withAlpha(root.color1, 0.22) : (isNight ? root.withAlpha(root.color2, 0.25) : root.subtleFill); iconFg: isMuted ? root.color1 : (isNight ? root.color2 : root.color4)
										function setRatio(r) { let cl = Math.max(0, Math.min(1, r)) * 100; if (modelData === "display") root.setBrightness(cl, false); else root.setAudioVol(modelData === "mic", cl) }
										onIconClicked: btn => { if (btn === Qt.RightButton) root.openSubmenu(modelData); else if (modelData === "display") { root.nightLightOn = !root.nightLightOn; nightLightApplyTimer.stop(); root.applyNightLight() } else root.toggleAudioMute(modelData === "mic") }
										onBarPressed: (btn, r) => { if (btn === Qt.RightButton || r < 0) { if (sysTrans.activeKey === "") root.openSubmenu(modelData) } else setRatio(r) }
										onBarMoved: r => setRatio(r)
									}
								}
								}
							}
							Component {
								id: sysAppearanceComp
								ColumnLayout {
									spacing: 6
								// Appearance Submenu (UI Blur, Animations, Animated Wallpapers)
								GridLayout {
									visible: sysTrans.activeKey === "appearance"; Layout.fillWidth: true; columns: 2; uniformCellWidths: true; rowSpacing: 8; columnSpacing: 8
									Repeater {
										model: sysTrans.activeKey === "appearance" ? [
											{ "key": "blur", "title": "UI Blur", "icon": "󰂵", "sub": root.isVM ? "Disabled in VM" : (root.blurActive ? "Glass Active" : "Solid Off"), "on": root.blurActive, "col": root.color5 },
											{ "key": "anim", "title": "Animations", "icon": "󰠠", "sub": root.animActive ? ("Smooth (" + root.cfgIslandAnimMs + "ms)") : "Instant (0ms)", "on": root.animActive, "col": root.color4 }
										] : []
										QsTile { required property var modelData; Layout.preferredWidth: 1; implicitHeight: 54; icon: modelData.icon; title: modelData.title; sub: modelData.sub; active: modelData.on; accentCol: modelData.col; onTileClicked: { if (modelData.key === "blur") root.toggleUiBlur(); else root.toggleUiAnimations() } }
									}
								}
								QsTile {
									visible: sysTrans.activeKey === "appearance"
									icon: root.animWallpapers ? "󰕧" : "󰸉"; title: "Animated Wallpapers"
									sub: root.wallSwitching ? "Switching wallpaper..." : (root.animWallpapers ? (root.shouldPlayAnimation ? "Playing (day_animated / night_animated)" : "Paused (Fullscreen / Standby)") : "Off • Static Power Saving (day / night)")
									extra: "Loaded: " + root.wallpaperLabel; active: root.animWallpapers; accentCol: root.color4
									subCol: root.wallSwitching ? root.color3 : (root.animWallpapers ? root.color4 : root.color2)
									onTileClicked: root.toggleWallpaperMode()
								}
								}
							}
							Component {
								id: sysBatteryComp
								ColumnLayout {
									spacing: 6
								// Battery & Power Submenu (Display-Style Flat Cards)
								QsScrollCol {
									visible: sysTrans.activeKey === "battery"; maxHeight: 440; spacing: 8
									QsMetricCard {
										visible: root.hasBattery
										icon: root.batCharging ? "󰂄" : (root.onBattery ? "󰁹" : "󰚥")
										title: root.batCharging ? "Battery • Charging" : (root.onBattery ? "Battery • Discharging" : "Battery • AC Power")
										sub: root.batHealth + " • " + root.batPowerDraw + " • Cycles: " + root.batCycles + " • " + root.batTech
										valueText: root.batPct + "%"; timeLabel: root.batTimeLabel; unitSuffix: "%"
										minBound: 0; maxBound: 100; autoScale: false; history: root.batHistory; accentCol: root.color2
									}
									Repeater {
										model: sysTrans.activeKey === "battery" ? (root.hasBattery ? [
											{ "key": "bat", "title": "On Battery", "icon": "󰁹", "active": root.onBattery, "col": root.color3 },
											{ "key": "ac", "title": "On AC Power", "icon": "󰚥", "active": !root.onBattery, "col": root.color2 }
										] : [{ "key": "ac", "title": "On AC Power", "icon": "󰚥", "active": true, "col": root.color2 }]) : []
										QsCard {
											id: pwrCard; required property var modelData
											property string srcKey: modelData.key
											property var cfg: root.pwrCfg[srcKey]
											property string openMenu: root.expandedPwrMenu.startsWith(srcKey + ":") ? root.expandedPwrMenu.substring(srcKey.length + 1) : ""
											function toggleMenu(m) { let id = srcKey + ":" + m; root.expandedPwrMenu = (root.expandedPwrMenu === id ? "" : id) }
											implicitHeight: pwrCardCol.implicitHeight + 16
											highlighted: modelData.active; accentCol: modelData.col

											ColumnLayout {
												id: pwrCardCol; anchors { top: parent.top; left: parent.left; right: parent.right; margins: 8 } spacing: 6
												RowLayout {
													Layout.fillWidth: true; spacing: 8
													QsIconBox { boxSize: 28; iconSize: 14; icon: pwrCard.modelData.icon; active: pwrCard.modelData.active; accentCol: pwrCard.modelData.col }
													QsText { text: pwrCard.modelData.title; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
													QsText { visible: root.hasBattery && pwrCard.modelData.active; text: "Active"; color: pwrCard.modelData.col; font.pixelSize: 10; font.bold: true }
												}
												QsChipBar {
													options: [{ "v": "quiet", "l": "Quiet" }, { "v": "balanced", "l": "Balanced" }, { "v": "performance", "l": "Performance" }]
													currentVal: pwrCard.cfg.profile; accentCol: pwrCard.modelData.col
													onPicked: val => root.updatePowerSetting(pwrCard.srcKey, "profile", val, true, false)
												}
												QsDropHeader { label: "Screen Off"; value: root.pwrMinLabel(pwrCard.cfg.screenOffMin); expanded: pwrCard.openMenu === "screen"; onToggled: pwrCard.toggleMenu("screen") }
												QsChipBar {
													visible: pwrCard.openMenu === "screen"
													options: pwrCard.openMenu === "screen" ? [{ "v": 2, "l": "2m" }, { "v": 5, "l": "5m" }, { "v": 10, "l": "10m" }, { "v": 15, "l": "15m" }, { "v": 30, "l": "30m" }, { "v": 0, "l": "Off" }] : []
													currentVal: pwrCard.cfg.screenOffMin; numericMatch: true
													onPicked: val => { root.updatePowerSetting(pwrCard.srcKey, "screenOffMin", val, false, true); root.expandedPwrMenu = "" }
												}
												QsDropHeader { label: "Auto Sleep"; value: root.pwrSleepSummary(pwrCard.cfg); expanded: pwrCard.openMenu === "sleep"; onToggled: pwrCard.toggleMenu("sleep") }
												QsOptList {
													visible: pwrCard.openMenu === "sleep"; currentVal: pwrCard.cfg.sleepAction
													options: pwrCard.openMenu === "sleep" ? (root.canHibernate ? ["suspend", "hibernate", "suspend-then-hibernate", "none"] : ["suspend", "none"]).map(a => ({ "v": a, "l": root.pwrActionLabel(a, false) })) : []
													onPicked: val => { root.updatePowerSetting(pwrCard.srcKey, "sleepAction", val, false, true); if (val === "none") root.expandedPwrMenu = "" }
												}
												QsChipBar {
													visible: pwrCard.openMenu === "sleep" && pwrCard.cfg.sleepAction !== "none"
													options: (pwrCard.openMenu === "sleep" && pwrCard.cfg.sleepAction !== "none") ? [{ "v": 5, "l": "5m" }, { "v": 10, "l": "10m" }, { "v": 15, "l": "15m" }, { "v": 30, "l": "30m" }, { "v": 60, "l": "60m" }] : []
													currentVal: pwrCard.cfg.sleepMin; numericMatch: true
													onPicked: val => { root.updatePowerSetting(pwrCard.srcKey, "sleepMin", val, false, true); root.expandedPwrMenu = "" }
												}
												QsDropHeader { visible: root.hasBattery; label: "Lid Close"; value: root.pwrActionLabel(pwrCard.cfg.lid, false); expanded: pwrCard.openMenu === "lid"; onToggled: pwrCard.toggleMenu("lid") }
												QsOptList {
													visible: root.hasBattery && pwrCard.openMenu === "lid"; currentVal: pwrCard.cfg.lid
													options: (root.hasBattery && pwrCard.openMenu === "lid") ? (root.canHibernate ? ["suspend", "hibernate", "suspend-then-hibernate", "lock", "ignore"] : ["suspend", "lock", "ignore"]).map(a => ({ "v": a, "l": root.pwrActionLabel(a, false) })) : []
													onPicked: val => { root.updatePowerSetting(pwrCard.srcKey, "lid", val, true, false); root.expandedPwrMenu = "" }
												}
											}
										}
									}
								}
								}
							}
							Component {
								id: sysRecComp
								ColumnLayout {
									spacing: 6
								// Screen Recorder Controls
								Repeater {
									model: sysTrans.activeKey === "rec" ? [
										{ "key": "sys", "icon": "󰕾", "title": "Record System Audio", "sub": root.recSysAudio ? "Enabled • Desktop Audio" : "Muted", "on": root.recSysAudio, "col": root.color4, "scol": root.recSysAudio ? root.color4 : root.color8 },
										{ "key": "mic", "icon": "󰍬", "title": "Record Microphone", "sub": root.recMicAudio ? "Enabled • Voice Input" : "Muted", "on": root.recMicAudio, "col": root.color4, "scol": root.recMicAudio ? root.color4 : root.color8 },
										{ "key": "area", "icon": "󰩭", "title": "Select Screen Region (slurp)", "sub": root.recAreaSelect ? "Custom Area Selection" : "Full Screen Recording", "on": root.recAreaSelect, "col": root.color4, "scol": root.recAreaSelect ? root.color4 : root.color8 }
									] : []
									QsTile {
										required property var modelData
										icon: modelData.icon; title: modelData.title; sub: modelData.sub; active: modelData.on; accentCol: modelData.col; subCol: modelData.scol
										onTileClicked: { if (modelData.key === "sys") root.recSysAudio = !root.recSysAudio; else if (modelData.key === "mic") root.recMicAudio = !root.recMicAudio; else root.recAreaSelect = !root.recAreaSelect }
									}
								}
								}
							}
							Component {
								id: sysCpuComp
								ColumnLayout {
									spacing: 6
								// System Info Graphs, Storage & Kernel Footer
								Repeater {
									model: sysTrans.activeKey === "cpu" ? [
										{ "icon": "󰻠", "title": root.cpuModel, "sub": "load " + root.cpuLoad + " • " + root.cpuThreads, "val": root.cpuUsage + "%", "time": "last 60 s", "unit": "%", "min": 0, "max": 100, "auto": true, "hist": root.cpuHistory, "col": root.color4 },
										{ "icon": "󰔏", "title": "Temperature", "sub": root.cpuTemp < 55 ? "Cool • Optimal" : (root.cpuTemp < 75 ? "Normal Load" : "High Thermal"), "val": root.cpuTemp + " °C", "time": "last 60 s", "unit": "°C", "min": 25, "max": 95, "auto": false, "hist": root.tempHistory, "col": root.cpuTemp >= 75 ? root.color1 : root.color3 },
										{ "icon": "󰍛", "title": "Memory", "sub": root.ramInfo + " • " + root.ramSlotsInfo, "val": root.ramPct + "%", "time": "last 60 s", "unit": "%", "min": 0, "max": 100, "auto": true, "hist": root.ramHistory, "col": root.color2 }
									] : []
									QsMetricCard { required property var modelData; icon: modelData.icon; title: modelData.title; sub: modelData.sub; valueText: modelData.val; timeLabel: modelData.time; unitSuffix: modelData.unit; minBound: modelData.min; maxBound: modelData.max; autoScale: modelData.auto; history: modelData.hist; accentCol: modelData.col }
								}
								QsBar { visible: sysTrans.activeKey === "cpu"; icon: "󰋊"; label: "Root (/) • " + root.diskRootInfo; pct: root.diskRootPct; accentCol: root.color6 }
								QsTile { visible: sysTrans.activeKey === "cpu"; interactive: false; icon: "󰌽"; iconFg: root.color4; title: "Kernel: " + root.kernelVer + "  •  Up: " + root.uptimeStr; sub: "Secondary Drive: " + root.diskSecInfo; subCol: root.color8 }
								}
							}
							Component {
								id: sysAudioComp
								ColumnLayout {
									spacing: 6
								// Display, Sound & Mic Sliders
								Repeater {
									model: [sysTrans.activeKey]
									QsBar {
										required property string modelData; interactive: true
										visible: sysTrans.activeKey === "" || (modelData !== "display" && sysTrans.activeKey === modelData)
										property bool isMuted: modelData === "sound" ? root.outMuted : (modelData === "mic" ? root.micMuted : false)
										property bool isNight: modelData === "display" && root.nightLightOn
										pct: modelData === "display" ? root.brightnessPct : (modelData === "sound" ? root.outVolPct : root.micVolPct)
										icon: modelData === "display" ? (isNight ? "󰖔" : "󰃠") : (modelData === "sound" ? (isMuted ? "󰖁" : (root.isHeadphones ? "󰋋" : "󰕾")) : (isMuted ? "󰍭" : (root.isHeadsetMic ? "󰋎" : "󰍬")))
										label: modelData === "display" ? (isNight ? "Display • Night Light" : "Display") : (modelData === "sound" ? "Sound" : "Mic")
										rightText: isMuted ? "Mute" : (pct + "%"); accentCol: isMuted ? root.color8 : root.color4
										iconBg: isMuted ? root.withAlpha(root.color1, 0.22) : (isNight ? root.withAlpha(root.color2, 0.25) : root.subtleFill); iconFg: isMuted ? root.color1 : (isNight ? root.color2 : root.color4)
										function setRatio(r) { let cl = Math.max(0, Math.min(1, r)) * 100; if (modelData === "display") root.setBrightness(cl, false); else root.setAudioVol(modelData === "mic", cl) }
										onIconClicked: btn => { if (btn === Qt.RightButton) root.openSubmenu(modelData); else if (modelData === "display") { root.nightLightOn = !root.nightLightOn; nightLightApplyTimer.stop(); root.applyNightLight() } else root.toggleAudioMute(modelData === "mic") }
										onBarPressed: (btn, r) => { if (btn === Qt.RightButton || r < 0) { if (sysTrans.activeKey === "") root.openSubmenu(modelData) } else setRatio(r) }
										onBarMoved: r => setRatio(r)
									}
								}

								// Audio Devices Submenu
								ColumnLayout {
									visible: sysTrans.activeKey === "sound" || sysTrans.activeKey === "mic"; Layout.fillWidth: true; spacing: 6
									QsText { text: "Available Devices"; color: root.color8; font.pixelSize: 11; font.bold: true }
									QsScrollCol {
										maxHeight: 340; spacing: 6
										Repeater {
											model: sysTrans.activeKey === "sound" ? root.audioSinks : (sysTrans.activeKey === "mic" ? root.audioSources : [])
											QsTile { required property var modelData; implicitHeight: 44; radius: 12; icon: sysTrans.activeKey === "sound" ? "󰕾" : "󰍬"; title: modelData.name; active: modelData.active; highlighted: modelData.active; onTileClicked: root.runAndPoll("wpctl set-default " + modelData.id) }
										}
									}
								}
								}
							}
							Component {
								id: sysDisplayComp
								ColumnLayout {
									spacing: 6
								// Display Submenu
								ColumnLayout {
									visible: sysTrans.activeKey === "display"; Layout.fillWidth: true; spacing: 8
									QsScrollCol {
										maxHeight: 360; spacing: 8
										Repeater {
											model: sysTrans.activeKey === "display" ? root.monitorsList : []
											QsCard {
												id: monCard; required property var modelData; required property int index
												implicitHeight: monCardCol.implicitHeight + 16
												ColumnLayout {
													id: monCardCol; anchors { top: parent.top; left: parent.left; right: parent.right; margins: 8 } spacing: 8
													QsBar {
														interactive: true; icon: "󰍹"; accentCol: root.color2; iconBg: root.withAlpha(root.color4, 0.2); iconFg: root.color4
														label: monCard.modelData.name + (root.monitorsList.length > 1 ? ("  •  #" + (monCard.index + 1)) : ""); pct: root.brightnessPct
														onBarPressed: (btn, r) => { if (r >= 0) root.setBrightness(r * 100, false) }
														onBarMoved: r => root.setBrightness(r * 100, false)
													}
													QsChipBar {
														options: [{ "v": "1.0", "l": "1.0x" }, { "v": "1.25", "l": "1.25x" }, { "v": "1.5", "l": "1.5x" }, { "v": "1.75", "l": "1.75x" }, { "v": "2.0", "l": "2.0x" }]
														currentVal: monCard.modelData.scale; numericMatch: true; fontSize: 11
														onPicked: val => root.setMonitor(monCard.modelData, "", val)
													}
													QsDropHeader {
														label: "Resolution"; value: root.fmtMode(monCard.modelData.curMode)
														expanded: root.expandedResMon === monCard.modelData.name
														onToggled: root.expandedResMon = (root.expandedResMon === monCard.modelData.name ? "" : monCard.modelData.name)
													}
													QsScrollCol {
														visible: root.expandedResMon === monCard.modelData.name; maxHeight: 180; spacing: 4
														QsOptList {
															rowHeight: 30; currentVal: monCard.modelData.curMode
															options: root.expandedResMon === monCard.modelData.name ? monCard.modelData.modes.map(m => ({ "v": m, "l": root.fmtMode(m) })) : []
															onPicked: val => { root.setMonitor(monCard.modelData, val, ""); root.expandedResMon = "" }
														}
													}
												}
											}
										}
									}
									QsBar {
										interactive: true; icon: "󰖔"; label: root.nightLightOn ? "Night Light • Active" : "Night Light • Off"
										pct: Math.round(((root.nightLightTemp - 2500) / 3500.0) * 100); rightText: root.nightLightTemp + " K"
										accentCol: root.nightLightOn ? root.color2 : root.color8; iconBg: root.nightLightOn ? root.color2 : root.subtleFill; iconFg: root.nightLightOn ? root.bg : root.color2
										function setKelvin(r) { if (r < 0) return; let k = Math.round((2500 + Math.max(0, Math.min(1, r)) * 3500) / 100) * 100; if (k === root.nightLightTemp && root.nightLightOn) return; root.nightLightTemp = k; root.nightLightOn = true; nightLightApplyTimer.restart() }
										onIconClicked: { root.nightLightOn = !root.nightLightOn; nightLightApplyTimer.stop(); root.applyNightLight() }
										onBarPressed: (btn, r) => setKelvin(r)
										onBarMoved: r => setKelvin(r)
									}
								}
								}
							}
							Component {
								id: sysTrayComp
								ColumnLayout {
									spacing: 6
								// System Tray Submenu
								QsScrollCol {
									visible: sysTrans.activeKey === "tray"; maxHeight: 400; spacing: 6
									QsCard { visible: SystemTray.items.values.length === 0; implicitHeight: 44; radius: 12; QsText { anchors.centerIn: parent; text: "No applications in System Tray"; color: root.color8 } }
									Repeater {
										model: sysTrans.activeKey === "tray" ? SystemTray.items.values : []
										QsTile { id: traySubCard; required property var modelData; implicitHeight: 46; radius: 12; iconSource: modelData.icon; title: modelData.title || modelData.tooltipTitle || modelData.id || "Tray App"; rightText: modelData.hasMenu ? "Menu / Open" : "Open"; onTileClicked: btn => root.activateTrayItem(modelData, centerPanelWin, traySubCard, btn) }
									}
								}
								}
							}
							Component {
								id: sysWirelessComp
								ColumnLayout {
									spacing: 6
									function focusPrompt() { if (root.wifiPromptSsid !== "") wifiPromptBox.focusInput() }
									Connections { target: root; function onWifiPromptSsidChanged() { wifiPromptBox.clearText() } }
								// Network & Bluetooth Submenu
								QsScrollCol {
									id: wirelessCol; visible: sysTrans.activeKey === "net" || sysTrans.activeKey === "bt"; maxHeight: 420; spacing: 8
									property bool isNet: sysTrans.activeKey === "net"
									onIsNetChanged: contentY = 0
									property bool hasHw: isNet ? root.hasWifiHw : root.hasBtAdapter
									property bool isEn: isNet ? root.wifiEnabled : root.btEnabled
									property var devList: isNet ? (root.wifiEnabled ? root.netList : []) : (root.btEnabled ? root.btList : [])
									property var savedList: isNet ? root.savedWifiList : root.pairedBtList

									QsTile { visible: wirelessCol.isNet; icon: "󰈀"; active: root.ethConnected; title: "Ethernet (" + (root.ethIface !== "" ? root.ethIface : "No port") + ")"; sub: root.ethIp; subCol: root.ethConnected ? root.color2 : root.color8; onTileClicked: root.toggleEthernet() }
									QsTile {
										implicitHeight: 50; active: wirelessCol.isEn; rightChip: true; rightText: (wirelessCol.hasHw && wirelessCol.isEn) ? "Scan" : ""
										icon: wirelessCol.isNet ? (wirelessCol.isEn ? "󰤨" : "󰤭") : ""; title: wirelessCol.isNet ? "Wi-Fi" : "Bluetooth"
										sub: !wirelessCol.hasHw ? "Hardware adapter not present" : (!wirelessCol.isEn ? (wirelessCol.isNet ? "Wi-Fi Off" : "Bluetooth Off") : ("Available: " + wirelessCol.devList.length + " • " + (wirelessCol.isNet ? "Saved: " : "Paired: ") + wirelessCol.savedList.length))
										subCol: wirelessCol.isEn ? root.color8 : root.color1
										onTileClicked: { if (!wirelessCol.hasHw) return; if (wirelessCol.isNet) root.runAndPoll("nmcli radio wifi " + (root.wifiEnabled ? "off" : "on")); else root.toggleBluetooth() }
										onRightClicked: root.runAndPoll(wirelessCol.isNet ? "nmcli dev wifi rescan 2>/dev/null || true" : "bluetoothctl --timeout 5 scan on >/dev/null 2>&1 &")
									}
									QsCard {
										visible: wirelessCol.hasHw && wirelessCol.savedList.length > 0; implicitHeight: savedCol.implicitHeight + 14
										hovered: savedDropHdr.hovered
										ColumnLayout {
											id: savedCol; anchors { top: parent.top; left: parent.left; right: parent.right; margins: 7 } spacing: 6
											QsDropHeader {
												id: savedDropHdr
												label: wirelessCol.isNet ? "Saved Networks" : "Paired Devices"
												value: wirelessCol.savedList.length + " saved"
												expanded: root.showSavedList
												onToggled: root.showSavedList = !root.showSavedList
											}
											ColumnLayout {
												visible: root.showSavedList; Layout.fillWidth: true; spacing: 4
												Repeater {
													model: root.showSavedList ? wirelessCol.savedList : []
													Rectangle {
														required property var modelData; Layout.fillWidth: true; implicitHeight: 32; radius: 8; color: root.subtleFill
														RowLayout {
															anchors { fill: parent; leftMargin: 8; rightMargin: 6 } spacing: 6
															QsText { text: wirelessCol.isNet ? "󰆼" : ""; color: root.color6; font.pixelSize: 13 }
															QsText { text: modelData.name; font.pixelSize: 11; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
															QsChip { text: "Connect"; textCol: root.color4; bgCol: root.subtleFillHover; radius: 6; onChipClicked: { if (wirelessCol.isNet) root.runAndPoll("nmcli connection up id " + root.shQuote(modelData.id)); else root.toggleBtDevice(modelData.id, false, true) } }
															QsChip { text: "Forget"; textCol: root.color1; bgCol: root.subtleFillHover; radius: 6; boldText: false; onChipClicked: root.runAndPoll(wirelessCol.isNet ? ("nmcli connection delete id " + root.shQuote(modelData.id)) : ("bluetoothctl remove " + modelData.id)) }
														}
													}
												}
											}
										}
									}
									QsInlineInput {
										id: wifiPromptBox; visible: wirelessCol.isNet && root.wifiPromptSsid !== ""
										placeholder: "Password for " + root.wifiPromptSsid + "..."
										editing: true; secret: true
										onCancelled: root.wifiPromptSsid = ""
										onSubmitted: val => { if (val !== "") root.runAndPoll("nmcli dev wifi connect " + root.shQuote(root.wifiPromptSsid) + " password " + root.shQuote(val)); root.wifiPromptSsid = "" }
									}
									Repeater {
										model: wirelessCol.visible ? wirelessCol.devList : []
										QsCard {
											id: devCard; required property var modelData
											property bool isExpanded: root.expandedDevInfo === modelData.id
											property bool isBusy: !wirelessCol.isNet && root.btBusyMac === modelData.id
											implicitHeight: isExpanded ? 74 : 44; radius: 12; clip: true
											highlighted: modelData.connected; hovered: devRowMouse.containsMouse || infoBtn.hovered
											ColumnLayout {
												anchors.fill: parent; anchors.margins: 6; spacing: 6
												RowLayout {
													Layout.fillWidth: true; spacing: 8
													Item {
														Layout.fillWidth: true; implicitHeight: 32
														RowLayout {
															anchors.fill: parent; spacing: 8
															QsIconBox { boxSize: 32; icon: wirelessCol.isNet ? "󰤨" : ""; active: modelData.connected; hovered: devRowMouse.containsMouse }
															QsText { text: modelData.ssid; font.bold: modelData.connected || devRowMouse.containsMouse; elide: Text.ElideRight; Layout.fillWidth: true }
															QsText { visible: devCard.isBusy || wirelessCol.isNet; text: devCard.isBusy ? "Working..." : (modelData.signal + "%"); color: devCard.isBusy ? root.color3 : ((modelData.connected || devRowMouse.containsMouse) ? root.color4 : root.color8); font.pixelSize: 10; font.bold: devCard.isBusy || modelData.connected || devRowMouse.containsMouse }
														}
														MouseArea {
															id: devRowMouse; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton
															onClicked: mouse => {
																if (mouse.button === Qt.RightButton) root.expandedDevInfo = (root.expandedDevInfo === modelData.id ? "" : modelData.id)
																else if (wirelessCol.isNet) {
																	if (modelData.connected) root.runAndPoll("nmcli con down id " + root.shQuote(modelData.ssid))
																	else if (root.savedWifiList.some(x => x.id === modelData.ssid) || modelData.sec === "Open" || modelData.sec === "" || modelData.sec === "--") root.runAndPoll("nmcli dev wifi connect " + root.shQuote(modelData.ssid))
																	else root.wifiPromptSsid = modelData.ssid
																} else root.toggleBtDevice(modelData.id, modelData.connected, Boolean(modelData.paired))
															}
														}
													}
													QsChip { id: infoBtn; implicitWidth: 26; implicitHeight: 26; fontSize: 13; boldText: false; text: "󰋼"; solidAccent: devCard.isExpanded; bgCol: devCard.isExpanded ? root.color4 : root.subtleFill; textCol: devCard.isExpanded ? root.bg : root.color4; onChipClicked: root.expandedDevInfo = (root.expandedDevInfo === modelData.id ? "" : modelData.id) }
												}
												Rectangle { visible: devCard.isExpanded; Layout.fillWidth: true; implicitHeight: 22; radius: 6; color: root.subtleFill; QsText { anchors { left: parent.left; leftMargin: 8; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter } text: modelData.details; color: root.color6; font.pixelSize: 10; elide: Text.ElideRight } }
											}
										}
									}
								}
								}
							}
							Component {
								id: sysPowerComp
								ColumnLayout {
									spacing: 6
								// Power Menu Submenu
								ColumnLayout {
									visible: sysTrans.activeKey === "power"; Layout.fillWidth: true; spacing: 6
									Repeater {
										model: sysTrans.activeKey === "power" ? [{ "icon": "󰑐", "label": "Reboot System", "act": "reboot" }, { "icon": "󰤄", "label": "Suspend", "act": "suspend" }, { "icon": "󰒲", "label": "Hibernate", "act": "hibernate" }, { "icon": "󰌾", "label": "Lock Screen", "act": "lock" }, { "icon": "󰍃", "label": "Log Out", "act": "logout" }] : []
										QsTile { required property var modelData; visible: modelData.act !== "hibernate" || root.canHibernate; implicitHeight: 46; icon: modelData.icon; iconFg: root.color4; title: modelData.label; onTileClicked: root.execPower(modelData.act) }
									}
								}
								}
							}
						}
					}
				}
			}

			// --- Right Pill Window (Audio & Brightness OSD) ---
			QsLayerWin {
				id: rightWin; modelData: islandWin.modelData; visible: root.barVisible && !root.screenLocked
				WlrLayershell.layer: islandWin.islandOnOverlay ? WlrLayer.Overlay : WlrLayer.Top; WlrLayershell.namespace: "waybar"
				anchors.left: true
				margins.top: 8 - islandWin.pad
				margins.left: Math.max(0, Math.min(islandWin.scrW - 40 - islandWin.pad * 2, Math.round((islandWin.scrW + islandWin.centerActiveW) / 2) + 10 - islandWin.pad))
				implicitWidth: 40 + islandWin.pad * 2
				implicitHeight: 40 + islandWin.pad * 2

				QsShadow { target: rightOsdPill; targetRadius: rightOsdPill.radius }
				Rectangle {
					id: rightOsdPill; anchors { top: parent.top; topMargin: islandWin.pad; left: parent.left; leftMargin: islandWin.pad } width: 40; height: 40; radius: 20
					property color osdAccent: root.osdMode === "mic" ? root.color2 : (root.osdMode === "brightness" ? root.color3 : root.color4)
					property bool isMutedNow: (root.osdMode === "volume" && root.outMuted) || (root.osdMode === "mic" && root.micMuted)
					color: rightHover.hovered ? osdAccent : root.withAlpha(root.bg, root.panelAlpha)
					Behavior on color { ColorAnimation { duration: root.hoverMs } }
					property real arcPct: root.osdMode === "brightness" ? (root.brightnessPct / 100.0) : (root.osdMode === "mic" ? (root.micMuted ? 0 : root.micVolPct / 100.0) : (root.outMuted ? 0 : root.outVolPct / 100.0))
					property string centerIcon: root.osdMode === "brightness" ? "󰃠" : (root.osdMode === "mic" ? (root.micMuted ? (root.isHeadsetMic ? "󰋐" : "󰍭") : (root.isHeadsetMic ? "󰋎" : "󰍬")) : (root.outMuted ? (root.isHeadphones ? "󰟎" : "󰖁") : (root.isHeadphones ? "󰋋" : "󰕾")))
					QsWinHover { id: rightHover; track: rightWin.visible }
					QsRing { anchors.fill: parent; pct: rightOsdPill.arcPct; strokeCol: rightHover.hovered ? root.bg : rightOsdPill.osdAccent; trackCol: rightHover.hovered ? root.withAlpha(root.bg, 0.25) : root.subtleFillHover }
					QsText { anchors.centerIn: parent; text: rightOsdPill.centerIcon; color: rightHover.hovered ? root.bg : (rightOsdPill.isMutedNow ? root.color1 : root.fg); font.pixelSize: 15; font.bold: true; Behavior on color { ColorAnimation { duration: root.hoverMs } } }
					MouseArea {
						anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton
						onClicked: mouse => { if (mouse.button === Qt.RightButton) root.runCmd("pavucontrol"); else root.toggleAudioMute(root.osdMode === "mic") }
						onWheel: wheel => { let d = wheel.angleDelta.y > 0 ? 5 : -5; if (root.osdMode === "brightness") root.setBrightness(root.brightnessPct + d, true); else root.setAudioVol(root.osdMode === "mic", (root.osdMode === "mic" ? root.micVolPct : root.outVolPct) + d) }
					}
				}
			}
		}
	}

	// === NOTIFICATION POPUPS ===
	Variants {
		model: Quickshell.screens
		Scope {
			id: notifScope
			required property var modelData
			Variants {
				model: [0, 1, 2, 3]
				PanelWindow {
					id: nsWin
					required property var modelData
					property int slotIdx: Number(modelData)
					property int popPad: (root.isHyprland && !root.blurActive) ? 12 : 0
					property var notifObj: slotIdx < root.popupNotifications.length ? root.popupNotifications[slotIdx] : null
					screen: notifScope.modelData
					visible: root.centerMode === "none" && !root.hoverPreviewActive && !root.screenLocked && notifObj !== null
					WlrLayershell.exclusionMode: ExclusionMode.Ignore
					WlrLayershell.layer: WlrLayer.Overlay
					WlrLayershell.namespace: "swaync-notification-window"
					anchors { top: true }
					color: "transparent"
					margins.top: 56 + slotIdx * 78 - popPad
					implicitWidth: 360 + popPad * 2
					implicitHeight: 68 + popPad * 2
					QsShadow { target: popCard; targetRadius: popCard.radius }
					Rectangle {
						id: popCard; anchors { fill: parent; margins: nsWin.popPad }
						radius: 16; color: root.withAlpha(root.bg, root.panelAlpha); border.width: 2; border.color: root.color4; clip: true
						ColumnLayout {
							anchors.fill: parent; anchors.margins: 12; spacing: 3
							QsText { text: (nsWin.notifObj && nsWin.notifObj.summary) ? nsWin.notifObj.summary : "Notification"; color: root.color4; font.pixelSize: 13; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
							QsText { text: (nsWin.notifObj && nsWin.notifObj.body) ? nsWin.notifObj.body : ""; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
						}
						MouseArea {
							anchors.fill: parent
							onClicked: {
								let a = root.popupNotifications.slice()
								if (nsWin.slotIdx < a.length) { a.splice(nsWin.slotIdx, 1); root.popupNotifications = a }
							}
						}
					}
				}
			}
		}
	}

	// === UNIFIED LOGIN & LOCKSCREEN ===
	PamContext {
		id: pamLock; config: "login"
		onResponseRequiredChanged: { if (responseRequired && root.authBusy) respond(root.pendingPassword) }
		onCompleted: result => {
			root.authBusy = false; root.pendingPassword = ""
			if (result === PamResult.Success) { root.runCmd("rm -f \"${XDG_RUNTIME_DIR:-/run/user/$UID}/qs_lock_active\" 2>/dev/null || true"); root.isMonitorDpmsOff = false; root.screenLocked = false; root.isInitialLogin = false; root.authError = false; root.lockPromptActive = false; root.checkFirstRunNiri() }
			else { root.authError = true; root.lockPromptActive = true }
		}
	}
	Process {
		id: switchAuthProc
		command: ["bash", "-c", "printf '%s\\n' \"$QS_PW\" | setsid -w su -c true \"$QS_TARGET_USER\" >/dev/null 2>&1"]
		environment: ({ "QS_PW": root.pendingPassword, "QS_TARGET_USER": root.selectedUser })
		onExited: (code, status) => { root.authBusy = false; root.pendingPassword = ""; if (code === 0) { root.authError = false; root.cleanExitSession(root.selectedUser) } else { root.authError = true; root.lockPromptActive = true } }
	}

	Variants {
		model: Quickshell.screens
		QsLayerWin {
			id: lockWin; fullScreen: true; visible: root.screenLocked; color: root.bg
			property bool isPrimaryLock: modelData === Quickshell.screens[0]
			WlrLayershell.layer: WlrLayer.Overlay; WlrLayershell.namespace: "lockscreen"
			WlrLayershell.keyboardFocus: root.screenLocked ? (isPrimaryLock ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand) : WlrKeyboardFocus.None
			Loader {
				anchors.fill: parent; active: root.screenLocked
				sourceComponent: Item {
					id: lockBody; anchors.fill: parent; property int focusTries: 0
					property int lockTex: root.calcMaxTex(lockWin.screen, lockWin.devicePixelRatio, !root.showLiveLockWall && root.blurActive && root.cfgLockBlurMax > 0)
					Component.onCompleted: { root.isMonitorDpmsOff = false; root.lockPromptActive = false; root.authError = false; focusTries = 0; pwLockInput.text = ""; if (lockWin.isPrimaryLock) pwLockInput.forceActiveFocus() }
					Timer { interval: 250; running: lockWin.isPrimaryLock && !pwLockInput.activeFocus && lockBody.focusTries < 6; repeat: true; onTriggered: { lockBody.focusTries++; pwLockInput.forceActiveFocus() } }
					HoverHandler { onPointChanged: { if (root.isMonitorDpmsOff) root.isMonitorDpmsOff = false } }

					Image { id: lockWall; anchors.fill: parent; clip: true; source: root.staticWallSource; sourceSize: Qt.size(lockBody.lockTex, lockBody.lockTex); fillMode: Image.PreserveAspectCrop; asynchronous: true; cache: true; visible: root.showLiveLockWall || !root.blurActive || root.cfgLockBlurMax <= 0 }
					MultiEffect { anchors.fill: parent; source: lockWall; visible: !root.showLiveLockWall && root.blurActive && root.cfgLockBlurMax > 0 && root.staticWallSource !== ""; blurEnabled: visible; blurMax: root.cfgLockBlurMax; blur: 0.85; autoPaddingEnabled: false }
					Loader { anchors.fill: parent; active: root.showLiveLockWall && root.wallpaperPath !== "" && !root.isMonitorDpmsOff; sourceComponent: QsWallMedia { anchors.fill: parent; activeVideo: root.isVideoFile; activeGif: root.isAnimatedGif; mediaPath: root.wallpaperPath } }
					Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.38) }
					MouseArea { anchors.fill: parent; onClicked: { root.isMonitorDpmsOff = false; root.lockPromptActive = true; if (!pwLockInput.activeFocus) pwLockInput.forceActiveFocus() } }

					ColumnLayout {
						anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: Math.round(parent.height * 0.13) } spacing: 10
						QsText { Layout.alignment: Qt.AlignHCenter; text: root.timeStr; font.pixelSize: 84; font.weight: Font.Light }
						QsText { Layout.alignment: Qt.AlignHCenter; text: root.lockDateFormatted; color: root.withAlpha(root.fg, 0.85); font.pixelSize: 14; font.bold: true; font.letterSpacing: 6 }
						QsText { Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 8; text: root.lockWeatherMain; color: root.color4; font.pixelSize: 24; font.bold: true; font.letterSpacing: 2 }
						QsText { Layout.alignment: Qt.AlignHCenter; visible: root.lockWeatherSub !== ""; text: root.lockWeatherSub; color: root.withAlpha(root.fg, 0.78); font.pixelSize: 14; font.letterSpacing: 1.5 }
					}

					ColumnLayout {
						anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: Math.round(parent.height * 0.14) } spacing: 6
						QsText { Layout.alignment: Qt.AlignHCenter; text: root.usersList.length > 1 ? "‹   SELECT USER   ›" : "USER"; color: root.withAlpha(root.fg, 0.55); font.pixelSize: 10; font.letterSpacing: 4 }
						Item {
							id: carouselBox; Layout.alignment: Qt.AlignHCenter; implicitWidth: root.usersList.length > 1 ? 380 : 200; implicitHeight: 32; clip: true
							property real dragOffset: 0; property real pressStartX: 0; property bool isDragging: false
							NumberAnimation { id: snapAnim; target: carouselBox; property: "dragOffset"; to: 0; duration: root.animActive ? 160 : 0; easing.type: Easing.OutQuad }
							Repeater {
								model: root.usersList.length > 1 ? [-1, 0, 1] : [0]
								Item {
									required property int modelData
									property int uIdx: { let n = root.usersList.length; return n > 0 ? ((root.selectedUserIdx + modelData % n + n) % n) : 0 }
									property string uName: root.usersList.length > 0 ? root.usersList[uIdx] : root.currentSessionUser
									property bool isCenter: modelData === 0
									property bool willDisconnect: !root.isInitialLogin && root.isSwitchingUser && uName === root.currentSessionUser
									width: 120; height: 32; x: (carouselBox.width / 2 - width / 2) + (modelData * 126) + carouselBox.dragOffset
									scale: isCenter ? 1.0 : 0.82; opacity: isCenter ? 1.0 : (willDisconnect ? 0.92 : 0.45)
									Behavior on x { enabled: !carouselBox.isDragging; NumberAnimation { duration: root.animActive ? 160 : 0; easing.type: Easing.OutQuad } }
									Behavior on scale { NumberAnimation { duration: root.animActive ? 160 : 0; easing.type: Easing.OutQuad } }
									Behavior on opacity { NumberAnimation { duration: root.animActive ? 160 : 0 } }
									QsText { anchors.centerIn: parent; text: parent.uName.toUpperCase(); color: parent.willDisconnect ? root.color1 : (parent.isCenter ? root.fg : root.withAlpha(root.fg, 0.8)); font.pixelSize: parent.isCenter ? 16 : 13; font.bold: parent.isCenter || parent.willDisconnect; font.letterSpacing: 3; Behavior on color { ColorAnimation { duration: root.animActive ? 140 : 0 } } }
								}
							}
							MouseArea {
								anchors.fill: parent; hoverEnabled: true
								onPressed: mouse => { snapAnim.stop(); carouselBox.pressStartX = mouse.x; carouselBox.isDragging = true }
								onPositionChanged: mouse => { if (!pressed || root.usersList.length <= 1) return; let dx = mouse.x - carouselBox.pressStartX; if (dx > 64) { root.cycleUser(-1); carouselBox.pressStartX = mouse.x; carouselBox.dragOffset = 0 } else if (dx < -64) { root.cycleUser(1); carouselBox.pressStartX = mouse.x; carouselBox.dragOffset = 0 } else carouselBox.dragOffset = dx }
								onReleased: mouse => { let dx = mouse.x - carouselBox.pressStartX; carouselBox.isDragging = false; if (Math.abs(dx) < 8) { if (root.usersList.length > 1 && mouse.x < width * 0.33) root.cycleUser(-1); else if (root.usersList.length > 1 && mouse.x > width * 0.67) root.cycleUser(1); else root.lockPromptActive = !root.lockPromptActive } snapAnim.restart(); if (!pwLockInput.activeFocus) pwLockInput.forceActiveFocus() }
								onWheel: wheel => { if (root.usersList.length > 1) root.cycleUser(wheel.angleDelta.y > 0 ? -1 : 1) }
							}
						}
						Item {
							Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 8; implicitWidth: 230; implicitHeight: 34
							opacity: (root.lockPromptActive || pwLockInput.text.length > 0 || root.authError || root.authBusy) ? 1.0 : 0.0
							Behavior on opacity { NumberAnimation { duration: root.animActive ? 150 : 0; easing.type: Easing.OutQuad } }
							TextInput {
								id: pwLockInput; anchors { fill: parent; bottomMargin: 6 } verticalAlignment: TextInput.AlignVCenter; horizontalAlignment: TextInput.AlignHCenter
								echoMode: TextInput.Password; passwordCharacter: "•"; color: root.fg; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 18; font.letterSpacing: 6
								onTextChanged: { root.isMonitorDpmsOff = false; if (text.length > 0) { root.authError = false; root.lockPromptActive = true } else if (!root.authError && !root.authBusy) root.lockPromptActive = false }
								Keys.onLeftPressed: event => { if (text.length === 0 && root.usersList.length > 1) { root.cycleUser(-1); event.accepted = true } }
								Keys.onRightPressed: event => { if (text.length === 0 && root.usersList.length > 1) { root.cycleUser(1); event.accepted = true } }
								Keys.onEscapePressed: { text = ""; root.authError = false; root.lockPromptActive = false }
								Keys.onReturnPressed: { if (root.authBusy || text === "") return; root.authError = false; root.authBusy = true; root.pendingPassword = text; text = ""; if (root.isSwitchingUser) switchAuthProc.running = true; else pamLock.start() }
							}
							QsText {
								id: errStatusTxt; anchors { centerIn: parent; verticalCenterOffset: -3 } visible: pwLockInput.text.length === 0 && (root.authError || root.authBusy)
								text: root.authBusy ? "VERIFYING..." : "WRONG PASSWORD"; color: root.authBusy ? root.color4 : "#ff3b5c"; font.pixelSize: 11; font.bold: true; font.letterSpacing: 3
								SequentialAnimation on opacity { running: root.authError && pwLockInput.text.length === 0; loops: Animation.Infinite; NumberAnimation { from: 1.0; to: 0.15; duration: 280; easing.type: Easing.InOutQuad } NumberAnimation { from: 0.15; to: 1.0; duration: 280; easing.type: Easing.InOutQuad } onRunningChanged: { if (!running) errStatusTxt.opacity = 1.0 } }
							}
							Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1.5; color: root.authError ? "#ff3b5c" : ((pwLockInput.text.length > 0 || root.authBusy) ? root.color4 : root.withAlpha(root.fg, 0.6)); Behavior on color { ColorAnimation { duration: root.animActive ? 150 : 0 } } }
						}
						QsText { Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 4; visible: !root.isInitialLogin && root.isSwitchingUser; text: "⚠ LOGGING IN AS " + root.selectedUser.toUpperCase() + " WILL DISCONNECT " + root.currentSessionUser.toUpperCase(); color: root.color1; font.pixelSize: 10; font.bold: true; font.letterSpacing: 1.5 }
					}

					RowLayout {
						anchors { left: parent.left; bottom: parent.bottom; leftMargin: 36; bottomMargin: 28 } spacing: 10
						QsText { text: "SESSION"; color: root.withAlpha(root.fg, 0.65); font.pixelSize: 14; font.letterSpacing: 2.5 }
						QsText { text: "|"; color: root.color4; font.pixelSize: 14; font.bold: true }
						QsText { text: root.isHyprland ? "HYPRLAND" : "NIRI"; font.pixelSize: 14; font.bold: true; font.letterSpacing: 2.5 }
					}
					Rectangle {
						visible: root.activePlayer !== null; anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 }
						implicitWidth: lockMediaRow.implicitWidth + 28; implicitHeight: 44; radius: 22; color: root.withAlpha(root.bg, 0.55); border.width: 1; border.color: root.withAlpha(root.color4, 0.45)
						RowLayout {
							id: lockMediaRow; anchors.centerIn: parent; spacing: 12
							QsAlbumArt { boxSize: 28; radius: 7; iconSize: 15 }
							QsText { Layout.maximumWidth: 240; font.pixelSize: 13; elide: Text.ElideRight; text: (root.activePlayer && root.activePlayer.trackTitle) ? (root.activePlayer.trackTitle + (root.activePlayer.trackArtist ? " — " + root.activePlayer.trackArtist : "")) : "Media Playing" }
							QsMediaControls { btnSize: 24; playSize: 24; iconSize: 16; playIconSize: 17; spacing: 10; pillBg: false }
						}
					}
					Item {
						anchors { right: parent.right; bottom: parent.bottom; rightMargin: 36; bottomMargin: 28 } implicitWidth: 150; implicitHeight: lockPowerHover.hovered ? lockPowerCol.implicitHeight : 28
						HoverHandler { id: lockPowerHover }
						ColumnLayout {
							id: lockPowerCol; anchors { right: parent.right; bottom: parent.bottom } spacing: 8
							Repeater {
								model: [
									{ "label": "HIBERNATE", "act": "hibernate", "col": root.color4, "always": false },
									{ "label": "SUSPEND", "act": "suspend", "col": root.color4, "always": false },
									{ "label": "REBOOT", "act": "reboot", "col": root.color4, "always": false },
									{ "label": "SHUTDOWN", "act": "poweroff", "col": root.color1, "always": true }
								]
								Rectangle {
									required property var modelData
									visible: (modelData.always || lockPowerHover.hovered) && (modelData.act !== "hibernate" || root.canHibernate)
									Layout.alignment: Qt.AlignRight; implicitWidth: pwrOptTxt.implicitWidth + 18; implicitHeight: 28; radius: 8
									color: pwrOptMouse.containsMouse ? modelData.col : "transparent"
									Behavior on color { ColorAnimation { duration: root.hoverMs } }
									QsText { id: pwrOptTxt; anchors.centerIn: parent; text: modelData.label; color: pwrOptMouse.containsMouse ? root.bg : root.withAlpha(root.fg, modelData.always ? 0.85 : 0.80); font.pixelSize: 14; font.bold: modelData.always || pwrOptMouse.containsMouse; font.letterSpacing: 2 }
									MouseArea { id: pwrOptMouse; anchors.fill: parent; hoverEnabled: true; onClicked: root.execPower(modelData.act) }
								}
							}
						}
					}
				}
			}
		}
	}
}
