import QtQuick
import qs.modules.iris.background
import qs.modules.iris.style
import "nativeWallpaper" as Native

Item {
    id: root
    required property var screen

    readonly property string outputName: root.screen?.name ?? ""
    readonly property alias wallpaperPath: wallpaper.wallpaperPath
    readonly property bool moving: wallpaper.videoUrl.length > 0 && !wallpaper.videoPaused
    signal gradeUpdated()

    function publish(): void {
        IrisWallpaper.update(root.outputName, wallpaper.wallpaperPath);
    }
    onOutputNameChanged: publish()

    Native.Wallpaper {
        id: wallpaper
        screen: root.screen
        onWallpaperPathChanged: root.publish()
    }

    Native.Backdrop {
        id: backdrop
        anchors.fill: parent
        screenName: root.outputName
        dpr: root.screen?.devicePixelRatio ?? 1
        wallpaperPath: wallpaper.wallpaperPath
        url: wallpaper.wallpaperUrl
        fit: wallpaper.fit
        transition: wallpaper.transition
        videoUrl: wallpaper.videoUrl
        live: wallpaper.live
        videoMuted: wallpaper.videoMuted
        videoVolume: wallpaper.videoVolume
        videoPaused: wallpaper.videoPaused
    }

    Loader {
        anchors.fill: parent
        // An external player is not part of this texture.
        active: !wallpaper.live && root.wallpaperPath.length > 0
            && (IrisStyle.afterglowWallpaper || IrisStyle.leakWallpaper)
        sourceComponent: IrisStyle.afterglowWallpaper ? afterglow : leak
        onItemChanged: root.gradeUpdated()
    }

    Component {
        id: afterglow
        IrisAfterglowWallpaper {
            source: backdrop
            live: root.moving
            onShown: root.gradeUpdated()
        }
    }

    Component {
        id: leak
        IrisLeakWallpaper {
            source: backdrop
            picture: root.wallpaperPath
            live: root.moving && IrisStyle.leakBackdrop !== "light"
            onShown: root.gradeUpdated()
        }
    }

    Native.ScenePointer {
        anchors.fill: parent
        output: root.outputName
        active: wallpaper.scenePointer && wallpaper.live
    }
}
