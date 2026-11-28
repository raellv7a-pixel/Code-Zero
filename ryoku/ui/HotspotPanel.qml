pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import "Singletons"

ColumnLayout {
    id: root

    readonly property var profile: Hotspot.status
    property bool advanced: false
    property bool passwordShown: false
    property string displayedPassword: ""
    property string qr: ""
    property string confirmation: ""
    property string draftName: ""
    property string draftPassword: ""
    property bool nameChanged: false
    property bool restartNeeded: false
    property int shareRequest: 0
    readonly property bool locked: Hotspot.locked
    readonly property var adapter: Hotspot.adapter
    readonly property var channels: adapter?.channels?.[profile.band] ?? []
    readonly property var widths: channels.find(c => c.number === profile.channel)?.widths ?? []
    readonly property string credentialsVersion: (profile.uuid ?? "") + ":" + (profile.revision ?? "")
    readonly property string savedName: profile.ssid ?? "Ryoku"

    spacing: Tokens.s3
    onSavedNameChanged: if (!nameChanged) draftName = savedName
    onCredentialsVersionChanged: root.hideCredentials()
    onVisibleChanged: if (!visible) {
        root.hideCredentials();
        root.draftPassword = "";
        root.draftName = root.savedName;
        root.nameChanged = false;
        root.confirmation = "";
    }
    Component.onCompleted: draftName = savedName

    function hideCredentials(): void {
        root.shareRequest++;
        root.passwordShown = false;
        root.displayedPassword = "";
        root.qr = "";
    }

    function reveal(asQR: bool): void {
        if (asQR ? !!root.qr : root.passwordShown) { root.hideCredentials(); return; }
        if (!asQR && root.draftPassword !== "") { root.passwordShown = true; return; }
        root.hideCredentials();
        const serial = root.shareRequest;
        const version = root.credentialsVersion;
        Hotspot.share(asQR, (ok, result) => {
            if (!ok || !root.visible || serial !== root.shareRequest || version !== root.credentialsVersion) return;
            if (asQR) root.qr = result;
            else { root.displayedPassword = result; root.passwordShown = true; }
        });
    }

    function save(changes, reconnect): bool {
        const wasOn = Hotspot.on;
        return Hotspot.command("save", changes, ok => {
            if (ok && wasOn && reconnect) root.restartNeeded = true;
            if (!ok) return;
            root.hideCredentials();
            if (changes.ssid !== undefined) root.nameChanged = false;
            if (changes.password !== undefined) root.draftPassword = "";
        });
    }

    function saveBasic(): void {
        const changes = {};
        if (root.nameChanged && root.draftName !== root.savedName) changes.ssid = root.draftName;
        if (root.draftPassword !== "") changes.password = root.draftPassword;
        if (Object.keys(changes).length) root.save(changes, true);
    }

    function toggle(): void {
        Hotspot.toggle(ok => { if (ok) root.restartNeeded = false; });
    }

    function statusText(): string {
        if (Hotspot.statusFailed) return I18n.tr("Hotspot status is unavailable.");
        if (!Hotspot.ready) return I18n.tr("Checking hotspot status…");
        if (profile.state === "starting") return I18n.tr("Starting…");
        if (profile.state === "stopping") return I18n.tr("Stopping…");
        if (Hotspot.on) return I18n.tr("Active on %1").arg(profile.activeDevice || I18n.tr("Wi-Fi"));
        if (!profile.radio) return I18n.tr("Wi-Fi is off");
        if (!root.adapter) return I18n.tr("No hotspot-capable Wi-Fi adapter is available.");
        return I18n.tr("Off");
    }

    Timer {
        interval: 4000
        repeat: true
        triggeredOnStart: true
        running: root.visible
        onTriggered: Hotspot.refresh(true)
    }

    component Copy: Text {
        Layout.fillWidth: true
        color: Tokens.inkMuted
        font.family: Tokens.ui
        font.pixelSize: Tokens.fSmall
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }
    component Label: Copy {
        color: Tokens.ink
        font.pixelSize: Tokens.fRow
        font.weight: Font.DemiBold
    }
    component Choice: Controls.ComboBox {
        id: picker
        property string title
        property var choices: []
        property var value
        signal picked(var value)
        Layout.fillWidth: true
        implicitHeight: Math.max(30, Tokens.ctlH)
        model: choices
        textRole: "label"
        valueRole: "value"
        currentIndex: choices.findIndex(c => c.value === picker.value)
        displayText: picker.title + "  ·  " + (currentIndex >= 0 ? currentText : I18n.tr("Unavailable"))
        Accessible.name: title
        font.family: Tokens.ui
        font.pixelSize: Tokens.fSmall
        palette.button: Tokens.paper
        palette.buttonText: Tokens.ink
        palette.base: Tokens.paper
        palette.text: Tokens.ink
        onActivated: index => picker.picked(picker.choices[index].value)
    }

    RowLayout {
        Layout.fillWidth: true
        ColumnLayout {
            Layout.fillWidth: true
            Label { text: I18n.tr("Wi-Fi hotspot") }
            Copy { text: root.statusText() }
        }
        Sw {
            Accessible.name: I18n.tr("Wi-Fi hotspot")
            enabled: Hotspot.canToggle
            on: Hotspot.on
            opacity: enabled ? 1 : 0.5
            onToggled: root.toggle()
        }
    }
    Copy { text: I18n.tr("Share this computer’s internet connection. A Wi-Fi adapter used for the hotspot may disconnect from its current network.") }
    Copy { visible: !!Hotspot.error; text: Hotspot.error }
    Copy { visible: !!root.profile.issue; text: root.profile.issue ?? "" }

    ColumnLayout {
        Layout.fillWidth: true
        visible: (root.profile.candidates?.length ?? 0) > 0
        Copy { text: I18n.tr("An existing hotspot profile was found. Select it to keep its network name and password. Other saved networks are not changed.") }
        Repeater {
            model: root.profile.candidates ?? []
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Copy { text: parent.modelData.ssid + " · " + parent.modelData.id }
                Btn {
                    activeFocusOnTab: true
                    text: root.confirmation === parent.modelData.uuid ? I18n.tr("Confirm adoption") : I18n.tr("Use this profile")
                    armed: !Hotspot.busy
                    onAct: {
                        const uuid = parent.modelData.uuid;
                        if (root.confirmation !== uuid) { root.confirmation = uuid; return; }
                        Hotspot.command("adopt", { uuid: uuid }, ok => { if (ok) root.confirmation = ""; });
                    }
                }
            }
        }
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: Hotspot.ready && !root.profile.issue && (root.profile.candidates?.length ?? 0) === 0
        spacing: Tokens.s3
        Label { text: I18n.tr("Network name") }
        Field {
            Layout.fillWidth: true
            Accessible.name: I18n.tr("Network name")
            readOnly: root.locked
            clearOnEscape: false
            text: root.draftName
            onEdited: value => { root.draftName = value; root.nameChanged = true; }
            onAccepted: root.saveBasic()
        }
        Label { text: I18n.tr("Hotspot password") }
        RowLayout {
            Layout.fillWidth: true
            Field {
                Layout.fillWidth: true
                Accessible.name: I18n.tr("New hotspot password")
                placeholder: root.profile.uuid ? I18n.tr("Enter a new password") : I18n.tr("Leave blank to generate a password")
                secret: !root.passwordShown || root.displayedPassword !== ""
                sensitive: true
                readOnly: root.locked
                text: root.draftPassword
                onEdited: value => {
                    if (root.displayedPassword !== "") root.hideCredentials();
                    root.draftPassword = value;
                }
                onAccepted: root.saveBasic()
            }
            Btn {
                activeFocusOnTab: true
                text: I18n.tr(root.passwordShown ? "Hide" : "Show")
                armed: !root.locked && (!!root.draftPassword || !!root.profile.uuid)
                onAct: root.reveal(false)
            }
            Btn {
                activeFocusOnTab: true
                text: I18n.tr("Save")
                primary: true
                armed: !root.locked && !!root.draftName && ((root.nameChanged && root.draftName !== root.savedName) || !!root.draftPassword)
                onAct: root.saveBasic()
            }
        }
        Copy { visible: root.passwordShown && !!root.displayedPassword; text: root.displayedPassword; font.family: Tokens.mono }
        Copy { text: I18n.tr("Use 8–63 printable characters. Changes are saved in NetworkManager, including while the hotspot is off.") }
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                Label { text: I18n.tr("Start with the system") }
                Copy { text: I18n.tr("Start this hotspot at boot without opening the desktop. This reserves the selected Wi-Fi adapter.") }
                Copy {
                    visible: !root.profile.systemBoot && !root.adapter?.supplicant
                    text: I18n.tr("System startup is not available with this network backend and init system.")
                }
            }
            Sw {
                Accessible.name: I18n.tr("Start with the system")
                enabled: !root.locked && (!!root.profile.boot || (!!root.adapter && (root.profile.systemBoot || root.adapter.supplicant)))
                opacity: enabled ? 1 : 0.5
                on: root.profile.boot === true
                onToggled: value => root.save({ boot: value }, false)
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Btn {
                activeFocusOnTab: true
                text: I18n.tr(root.qr ? "Hide QR code" : "Show Wi-Fi QR code")
                armed: !root.locked && !!root.profile.uuid && root.profile.qrAvailable === true
                onAct: root.reveal(true)
            }
            Btn {
                activeFocusOnTab: true
                visible: Hotspot.on
                text: I18n.tr("Restart hotspot")
                armed: !root.locked && !Hotspot.transitioning
                onAct: Hotspot.command("restart", {}, ok => { if (ok) root.restartNeeded = false; })
            }
        }
        Copy { visible: Hotspot.ready && root.profile.qrAvailable === false; text: I18n.tr("QR codes are unavailable because qrencode is not installed.") }
        Copy { visible: root.restartNeeded && Hotspot.on; text: I18n.tr("Settings saved. Restart the hotspot to apply the changes; connected devices will disconnect briefly.") }
        Image {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 180
            Layout.preferredHeight: 180
            visible: !!root.qr
            source: root.qr
            cache: false
            smooth: false
            fillMode: Image.PreserveAspectFit
            Accessible.name: I18n.tr("Hotspot credentials QR code")
        }
        Copy { visible: !!root.qr; text: I18n.tr("Scan to join. Anyone who can see this code can read the saved credentials. Some older devices cannot join WPA3 from a QR code.") }
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: Hotspot.on
        Label { text: I18n.tr("Connected devices") }
        Copy {
            text: root.profile.clientsKnown ? (root.profile.clients.length
                ? I18n.tr("Currently connected: %1").arg(root.profile.clients.length)
                : I18n.tr("No devices connected."))
                : I18n.tr("This adapter does not currently report associated devices.")
        }
        Repeater {
            model: root.profile.clients ?? []
            Copy {
                required property var modelData
                text: [modelData.name, modelData.ip, modelData.mac].filter(value => value).join("  ·  ")
            }
        }
    }

    Btn {
        visible: Hotspot.ready && !root.profile.issue && (root.profile.candidates?.length ?? 0) === 0
        activeFocusOnTab: true
        text: root.advanced ? I18n.tr("Hide advanced settings") : I18n.tr("Advanced settings")
        onAct: root.advanced = !root.advanced
    }
    ColumnLayout {
        Layout.fillWidth: true
        visible: root.advanced && Hotspot.ready && !root.profile.issue && (root.profile.candidates?.length ?? 0) === 0
        spacing: Tokens.s3
        Choice {
            title: I18n.tr("Wi-Fi adapter")
            enabled: !root.locked && !root.profile.boot && Hotspot.adapters.length > 0
            choices: [{ label: I18n.tr("Automatic"), value: "" }].concat(Hotspot.adapters.map(d => ({ label: d.name, value: d.name })))
            value: root.profile.interface ?? ""
            onPicked: value => root.save({ interface: value }, true)
        }
        Copy { visible: root.profile.boot === true; text: I18n.tr("Turn off system startup before switching adapters.") }
        Choice {
            title: I18n.tr("Security")
            enabled: !root.locked && (!!root.adapter?.sae || root.profile.security === "sae")
            choices: root.adapter?.sae ? [{ label: "WPA2 Personal", value: "wpa-psk" }, { label: "WPA3 Personal", value: "sae" }]
                : [{ label: "WPA2 Personal", value: "wpa-psk" }]
            value: root.profile.security ?? "wpa-psk"
            onPicked: value => root.save({ security: value }, true)
        }
        Copy { visible: !root.adapter?.sae; text: I18n.tr("WPA3 hotspot mode is not reported by this adapter and backend.") }
        Choice {
            title: I18n.tr("Frequency")
            enabled: !root.locked && ((root.adapter?.bands?.length ?? 0) > 0 || !!root.profile.band)
            choices: [{ label: I18n.tr("Automatic"), value: "" }].concat((root.adapter?.bands ?? [])
                .filter(band => band !== "6GHz" || root.profile.security === "sae")
                .map(band => ({ label: ({ bg: "2.4 GHz", a: "5 GHz", "6GHz": "6 GHz" })[band], value: band })))
            value: root.profile.band ?? ""
            onPicked: value => root.save({ band: value }, true)
        }
        Choice {
            title: I18n.tr("Channel")
            enabled: !root.locked && root.channels.length > 0
            choices: [{ label: I18n.tr("Automatic"), value: 0 }].concat(root.channels.map(c => ({ label: String(c.number), value: c.number })))
            value: root.profile.channel ?? 0
            onPicked: value => root.save({ channel: value }, true)
        }
        Choice {
            title: I18n.tr("Channel width")
            enabled: !root.locked && root.widths.length > 0
            choices: [{ label: I18n.tr("Automatic"), value: 0 }].concat(root.widths.map(w => ({ label: w + " MHz", value: w })))
            value: root.profile.width ?? 0
            onPicked: value => root.save({ width: value }, true)
        }
        Copy {
            text: root.adapter?.supplicant ? I18n.tr("Only channels permitted by the adapter and regulatory settings are shown. Choose a frequency and channel to see available widths.")
                : I18n.tr("This network backend does not offer manual frequency, channel or width for hotspots.")
        }
        RowLayout {
            Layout.fillWidth: true
            Label { text: I18n.tr("Hide network name") }
            Sw {
                Accessible.name: I18n.tr("Hide network name")
                enabled: !root.locked && (root.adapter?.hidden === true || root.profile.hidden === true)
                opacity: enabled ? 1 : 0.5
                on: root.profile.hidden === true
                onToggled: value => root.save({ hidden: value }, true)
            }
        }
        Choice {
            title: I18n.tr("Client isolation")
            enabled: !root.locked && (root.adapter?.isolation === true || root.profile.isolation > -1)
            choices: [{ label: I18n.tr("System default"), value: -1 }, { label: I18n.tr("On"), value: 1 }, { label: I18n.tr("Off"), value: 0 }]
            value: root.profile.isolation ?? -1
            onPicked: value => root.save({ isolation: value }, true)
        }
        Copy {
            visible: !root.adapter?.hidden || !root.adapter?.isolation
            text: I18n.tr("A hidden network or device isolation may be unavailable with this Wi-Fi backend.")
        }
        Copy { text: I18n.tr("Wi-Fi generation is negotiated by the adapter and connected devices; generation and frequency are separate settings.") }
        Copy { text: I18n.tr("Internet sharing uses the system’s default route. NetworkManager does not select a separate internet connection for this hotspot.") }
    }
}
