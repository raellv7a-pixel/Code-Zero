// These are Prism's presentation chapters. Page IDs still belong to IrisOptions
// and the integrated settings providers; their row routes and actions stay there.
var chapters = [
    {
        title: "Look & feel",
        pages: [
            { id: "general", name: "Home", subtitle: "Quick settings, language, time and the way Settings opens." },
            { id: "appearance", name: "Style", subtitle: "Choose a preset or build a look of your own." },
            { id: "colour", name: "Colour", subtitle: "Set the palette, accent colours and how they adapt to your wallpaper." },
            { id: "surfaces", name: "Surfaces", subtitle: "Shape the materials, glass and edges of the interface." },
            { id: "typeIcons", name: "Type & icons", subtitle: "Choose fonts, icon styles and badges across Style-X." },
            { id: "appColours", name: "App colours", subtitle: "Carry the shell palette into supported applications." },
            { id: "wallpaper", name: "Wallpaper", subtitle: "Choose how wallpapers fill the screen, move and shuffle." },
            { id: "motion", name: "Interface motion", subtitle: "Control how Style-X panels and controls open, change shape and settle.", keywords: ["Motion"] },
            { id: "shellStyles", name: "Shell styles", subtitle: "Choose installed styles for the bar and subshells.", tint: "violet" }
        ]
    },
    {
        title: "Desktop & panels",
        pages: [
            { id: "bar", name: "Island", subtitle: "Arrange the bar, its pieces and the way they respond." },
            { id: "dock", name: "Dock", subtitle: "Choose where the dock appears and how it shows your apps." },
            { id: "bubbles", name: "Bubbles & Cards", subtitle: "Decide what bubbles and their expanded cards show." },
            { id: "desktop", name: "Desktop", subtitle: "Set up the desktop scene, backdrop and desktop menu." },
            { id: "widgets", name: "Widgets", subtitle: "Configure individual widgets, their placement and their power use." },
            { id: "sidebars", name: "Side Panels", subtitle: "Arrange what appears in the Focus and Today panels." },
            { id: "controlCenter", name: "Control Center", subtitle: "Choose the controls and layout of the quick settings panel." }
        ]
    },
    {
        title: "Displays & windows",
        pages: [
            { id: "display", name: "Displays", subtitle: "Arrange monitors, choose resolution and scale, and adjust colour and night light." },
            { id: "layout", name: "Window layout", subtitle: "Choose how windows tile, how far apart they sit and what space panels reserve.", keywords: ["Layout"] },
            { id: "windows", name: "Windows", subtitle: "Set borders and title bars, and choose rules for individual apps and layers." },
            { id: "glass", name: "Glass & effects", subtitle: "Adjust window blur, transparency, shadows and other visual effects." },
            { id: "movement", name: "Window animations", subtitle: "Control window and workspace transitions, timing and animation curves.", keywords: ["Movement"] },
            { id: "orbit", name: "Orbit", subtitle: "Customize the switcher for windows and workspaces." }
        ]
    },
    {
        title: "Keys & Apps",
        pages: [
            { id: "keyboard", name: "Keyboard", subtitle: "Choose layouts, key repeat and feedback when typing." },
            { id: "pointer", name: "Mouse & pointer", subtitle: "Tune the mouse, trackpad, cursor and hot corners." },
            { id: "shortcuts", name: "Keyboard shortcuts", subtitle: "Find, edit and add shortcuts for the desktop and your apps." },
            { id: "appMenu", name: "App Menu", subtitle: "Choose how apps are shown, organize your favorites and restore hidden apps.", keywords: ["launcher", "menu de aplicativos"] },
            { id: "quickApps", name: "Quick Apps", subtitle: "Use custom shortcuts to show and hide your favourite apps.", keywords: ["special workspace", "scratchpad", "workspace especial"] },
            { id: "appoverrides", name: "App overrides", subtitle: "Set appearance for one app without changing the desktop defaults.", glyph: "tune" }
        ]
    },
    {
        title: "Sound & media",
        pages: [
            { id: "sound", name: "Sound", subtitle: "Choose speakers and microphones, and set volume limits and feedback." },
            { id: "notifications", name: "Notifications", subtitle: "Manage banners, quiet hours and Do Not Disturb." },
            { id: "player", name: "Now Playing", subtitle: "Choose where playback controls and visualizers appear." },
            { id: "capture", name: "Screenshots & Recording", subtitle: "Set up region capture, annotations and recording quality." },
            { id: "anime", name: "Anime", subtitle: "Configure airing schedules and the Continue watching card." }
        ]
    },
    {
        title: "Voice transcription",
        pages: [
            { id: "dictation", name: "Models and shortcuts", subtitle: "Choose what transcribes your voice and how to start recording.", tint: "teal", keywords: ["Dictation", "VoxType", "speech to text", "ditado"] },
            { id: "dictation-audio", name: "Audio and text", subtitle: "Choose your microphone, language and how VoxType delivers the text.", tint: "teal" },
            { id: "dictation-service", name: "Service and diagnostics", subtitle: "Manage dictation feedback, privacy and the VoxType service.", tint: "teal" }
        ]
    },
    {
        title: "Connectivity & power",
        pages: [
            { id: "connections", name: "Connections", subtitle: "Manage Wi-Fi, Ethernet, Bluetooth, VPNs and phone connections.", tint: "blue" },
            { id: "power", name: "Graphics & Power", subtitle: "Change power profiles, tune the CPU and GPU, and set idle behaviour.", tint: "green" },
            { id: "battery", name: "Battery", subtitle: "Choose when Style-X warns you that the battery is low." },
            { id: "gaming", name: "Gaming", subtitle: "Choose what Style-X pauses or hides while you play in fullscreen." }
        ]
    },
    {
        title: "Session & security",
        pages: [
            { id: "privacy", name: "Privacy", subtitle: "Choose what stays private during screen sharing and recording.", glyph: "shield", tint: "indigo" },
            { id: "lock", name: "Lock", subtitle: "Configure and preview the lock screen." },
            { id: "login", name: "Login", subtitle: "Choose the look of the screen where you sign in." },
            { id: "session", name: "Session", subtitle: "Manage autostart programs and environment variables.", tint: "indigo" },
            { id: "profile", name: "Profile", subtitle: "Set your name and avatar, or transfer your Style-X profile.", tint: "violet" }
        ]
    },
    {
        title: "Tools & extensions",
        pages: [
            { id: "spotlight", name: "Spotlight", subtitle: "Find apps and files, use the clipboard and run quick actions." },
            { id: "sources", name: "Sources", subtitle: "Choose where Style-X gets forecasts and events, and how often it refreshes system readings." },
            { id: "rashin", name: "X IA", subtitle: "Manage the local vault, the X IA service and agent integrations.", tint: "blue" },
            { id: "fastfetch", name: "Fastfetch", subtitle: "Personalize the emblem and system details shown in your terminal.", tint: "teal" },
            { id: "addons", name: "Code-Zero Add-ons", subtitle: "Browse and manage Ryostore plugins and bundles.", tint: "violet" },
            { id: "system", name: "Community Hub", subtitle: "Explore widgets, themes and web apps shared by the community." }
        ]
    },
    {
        title: "Maintenance",
        pages: [
            { id: "updates", name: "Updates", subtitle: "Check for updates and choose how Style-X tells you about them.", tint: "green" },
            { id: "import", name: "Import configuration", subtitle: "Review and import configuration, and resolve shortcut conflicts.", tint: "orange" },
            { id: "about", name: "About", subtitle: "See version details, project credits and where to report an issue." }
        ]
    }
];

var categories = chapters.map(chapter => ({ title: chapter.title, pages: chapter.pages.map(page => page.id) }));
var pageIndex = Object.create(null);
var nextOrder = 0;
for (const chapter of chapters) {
    for (const page of chapter.pages) {
        pageIndex[page.id] = Object.assign({ group: chapter.title, order: nextOrder++ }, page);
    }
}

function pageMeta(id) {
    return pageIndex[id] ?? null;
}

// One display page keeps output selection and the timed layout transaction together.
// Relabel rows in Prism, not in their providers: group, path and spec identity are unchanged.
var displayGroups = [
    "Display arrangement", "Resolution & scale", "Colour & HDR", "Layout profiles",
    "Resolution presets", "Style-X on displays", "Night Light", "Comfort"
];
var captureGroups = [
    "Recording controls", "System recorder quality", "Recorder encoding",
    "Recording audio", "Recording files", "Discord copies"
];
var playerGroups = ["Media Center"];
var notificationGroups = ["Adaptive Notifications", "Banners", "Do Not Disturb", "Sound", "Apps"];
var networkGroups = ["Wi-Fi", "Hotspot", "Ethernet", "Bluetooth", "VPN", "DNS", "Phone"];
var privacyGroups = ["Streamer Mode", "Window protection"];
var appMenuGroups = ["Browsing", "Organization", "App visibility"];
var updateGroups = ["Status", "Update preferences", "Release notes", "Configuration changes"];
var displayAliases = {
    "Display arrangement": ["Screen"],
    "Colour & HDR": ["Colour"],
    "Style-X on displays": ["Screens", "Style-X"]
};
var modePaths = new Set([
    "ryoku.display.mode", "ryoku.display.customMode", "ryoku.display.scale",
    "ryoku.display.rotation", "ryoku.display.vrr", "ryoku.display.autoScale"
]);

function rowGroup(section, group, path) {
    if (section !== "display") return group;
    if (modePaths.has(path)) return "Resolution & scale";
    if (path === "ryoku.display.profile.keep" || path === "ryoku.display.profile.revert") return "Display arrangement";
    return groupAlias(section, group);
}

function groupAlias(page, group) {
    if (page === "display") {
        for (const title of Object.keys(displayAliases)) {
            if (displayAliases[title].includes(group)) return title;
        }
    }
    return group;
}

function legacyGroups(page, group) {
    return page === "display" && Object.prototype.hasOwnProperty.call(displayAliases, group) ? displayAliases[group] : [];
}

function groupOrder(page, group) {
    const groups = page === "display" ? displayGroups : page === "capture" ? captureGroups
        : page === "player" ? playerGroups : page === "notifications" ? notificationGroups
        : page === "connections" ? networkGroups : page === "privacy" ? privacyGroups
        : page === "appMenu" ? appMenuGroups : page === "updates" ? updateGroups : [];
    const index = groups.indexOf(group);
    return index < 0 ? groups.length : index;
}

// Native layout rows and the provider controls print on the same Keyboard card.
// Keep each subheading together while retaining the order within its controls.
function orderRows(page, rows) {
    if (page !== "keyboard") return;
    const parts = ["Keyboard", "Key repeat", "Key remaps", "Keyboard sounds", "Desktop changes"];
    const layouts = ["kbLayout.primary", "kbVariant.primary", "kbLayout.secondary", "kbVariant.secondary", "kbOptions.switch"];
    const ranked = rows.map((row, index) => {
        const part = parts.indexOf(row.part);
        const layout = layouts.indexOf(String(row.path).replace(/^ryoku\.desktop\.input\./, ""));
        return { row, index, part: part < 0 ? parts.length : part, layout: layout < 0 ? layouts.length : layout };
    });
    ranked.sort((a, b) => a.part - b.part || a.layout - b.layout || a.index - b.index);
    for (let i = 0; i < ranked.length; i++) rows[i] = ranked[i].row;
}
