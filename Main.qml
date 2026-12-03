import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts
import QtMultimedia

import gavqml

ApplicationWindow {
    id: mainWindow

    readonly property MediaComponent activeMedia: tiles[videoGrid.selectedSlot]
    readonly property string appTitle: qsTr("GAV Player")
    property bool controlsVisibleAlias: videoGrid.splitView ? tiles.some(tile => tile.visible && tile.controlsAreVisible) : activeMedia.controlsAreVisible
    property bool isDarkTheme: true
    property bool mediaControlsContainsMouse: false
    property var pendingStartupUrls: []
    property var pendingSubtitleUrls: []
    property int addedWhileNarrowed: 0
    property var droppedPlaylists: []
    property int hiddenWhileNarrowed: 0
    property bool muted: false
    readonly property bool hasNextItem: playList.queueLength > 0 || (appSettings.shuffle ? shuffleOrder.remaining > 0 : playlistView.canGoNext)
    readonly property bool hasPreviousItem: appSettings.shuffle ? shuffleOrder.canGoBack : playlistView.canGoPrevious
    property bool restoringSession: false
    readonly property url sessionPlaylistUrl: StandardPaths.writableLocation(StandardPaths.AppDataLocation) + "/session.m3u8"
    readonly property bool playlistOverlay: videoGrid.splitView || activeMedia.isVideoAndPlaying || loadingScreen.visible
    readonly property bool playlistOverlayOpen: playlistOverlay && playlistPanelOpen
    property bool playlistPanelOpen: false
    readonly property string rtspTransport: appSettings.rtspTransport
    readonly property bool dialogOpen: aboutDialog.opened || playbackErrorDialog.opened || updateDialog.opened || settingsDialog.opened || resumeDialog.opened || dropChoiceDialog.opened || goToTimeDialog.opened || openUrlDialog.opened || savePasswordsDialog.opened || confirmPasswordsDialog.opened
    readonly property bool shortcutsEnabled: !textInputFocused && !dialogOpen && !playlistPanel.popupOpen
    property bool shouldAutoPlay: false
    property bool syncingCurrent: false
    readonly property bool textInputFocused: activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit
    readonly property var tiles: [tile0, tile1, tile2, tile3]
    property real volume: AppConstants.defaultVolume

    function exitMiniPlayer() {
        if (!miniPlayerWindow.visible)
            return;
        activeMedia.mediaPlayer.videoOutput = activeMedia.videoOutput;
        miniPlayerWindow.visible = false;
        mainWindow.show();
        mainWindow.showNormal();
        mainWindow.raise();
        mainWindow.requestActivate();
    }
    function getMediaInfo(fileUrl) {
        var path = PlaybackUtils.displayAddress(fileUrl.toString());
        // On Windows, fileUrl can start with 'file:///'
        if (path.startsWith('file:///')) {
            path = path.substring(8);
        }
        // Strip trailing slashes (e.g. directory URLs)
        while (path.endsWith('/'))
            path = path.substring(0, path.length - 1);
        var name = path.substring(path.lastIndexOf('/') + 1);
        // Strip query ('?') and fragment ('#') parts from the file name
        var queryIndex = name.indexOf("?");
        var fragmentIndex = name.indexOf("#");
        var cutIndex = name.length;
        if (queryIndex !== -1 && queryIndex < cutIndex)
            cutIndex = queryIndex;
        if (fragmentIndex !== -1 && fragmentIndex < cutIndex)
            cutIndex = fragmentIndex;
        name = name.substring(0, cutIndex);
        if (isStreamUrl(fileUrl)) {
            return {
                "name": streamName(name, fileUrl),
                "path": fileUrl
            };
        }
        if (!name)
            return null;
        return {
            "name": name,
            "path": fileUrl
        };
    }
    function addToPlaylist(mediaInfo) {
        return playList.append([{
                "path": mediaInfo.path,
                "title": mediaInfo.name
            }]);
    }
    function togglePlaylistPanel() {
        if (playlistOverlay)
            playlistPanelOpen = !playlistPanelOpen;
    }
    function openAndPlay(url) {
        playlistPanelOpen = false;
        if (isPlaylistUrl(url)) {
            PlaylistFiles.load(url, supportedMediaExtensions(), "open");
            return;
        }
        var mediaInfo = getMediaInfo(url);
        if (!mediaInfo)
            return;
        selectPlaylistItem(addToPlaylist(mediaInfo));
    }
    function streamName(name, url) {
        if (!name)
            return PlaybackUtils.displayAddress(url.toString());
        try {
            return decodeURIComponent(name);
        } catch (error) {
            return name;
        }
    }
    function showOsd(text) {
        if (miniPlayerWindow.visible)
            miniPlayerWindow.showOsd(text);
        else
            activeMedia.showOsd(text);
    }
    function toggleFullScreen() {
        mainWindow.visibility = mainWindow.visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen;
    }
    function changeVolume(delta) {
        volume = Math.max(0, Math.min(1, volume + delta));
        if (miniPlayerWindow.visible)
            miniPlayerWindow.showOsd(qsTr("Volume: %1%").arg(Math.round(volume * 100)));
        else
            activeMedia.showVolume();
    }
    function changeSpeed(direction) {
        var speeds = AppConstants.playbackSpeeds;
        var player = activeMedia.mediaPlayer;
        var index = 0;
        for (var i = 1; i < speeds.length; i++) {
            if (Math.abs(speeds[i] - player.playbackRate) < Math.abs(speeds[index] - player.playbackRate))
                index = i;
        }
        var target = direction === 0 ? 1.0 : speeds[Math.max(0, Math.min(speeds.length - 1, index + direction))];
        player.playbackRate = target;
        showOsd(qsTr("Speed: %1x").arg(target));
    }
    function isPlaylistUrl(url) {
        var name = url.toString();
        if (isStreamUrl(url))
            name = name.split(/[?#]/)[0];
        return AppConstants.isPlaylistExtension(name.substring(name.lastIndexOf('.') + 1));
    }
    function isStreamUrl(url) {
        return PlaybackUtils.isStreamAddress(url);
    }
    function supportedMediaExtensions() {
        return AppConstants.videoExtensions.concat(AppConstants.audioExtensions);
    }
    function selectPlaylistItem(index) {
        if (index < 0 || index >= playList.count)
            return;
        if (playList.currentRow === index)
            playEntry(playList.idAt(index), true);
        else
            playList.currentRow = index;
    }
    function tileEntryIds() {
        var ids = [];
        for (var position = 1; position <= videoGrid.count; position++)
            ids.push(videoGrid.entryIds[videoGrid.slotAtPosition(position)]);
        return ids;
    }
    function otherTileEntryIds() {
        var ids = tileEntryIds();
        return videoGrid.splitView ? ids.filter(id => id !== playList.currentId) : [];
    }
    function nextItem() {
        var skip = otherTileEntryIds();
        var queued = playList.takeQueued();
        while (queued >= 0 && skip.indexOf(playList.idAt(queued)) >= 0)
            queued = playList.takeQueued();
        if (queued >= 0) {
            selectPlaylistItem(queued);
        } else if (appSettings.shuffle) {
            var next = shuffleOrder.next(false);
            for (var tries = 0; next >= 0 && skip.indexOf(next) >= 0 && tries < playList.count; tries++)
                next = shuffleOrder.next(false);
            selectPlaylistItem(playList.rowForId(next));
        } else {
            selectPlaylistItem(playlistView.nextRowExcluding(skip, false));
        }
    }
    function previousItem() {
        var skip = otherTileEntryIds();
        if (appSettings.shuffle) {
            var previous = shuffleOrder.previous();
            for (var tries = 0; previous >= 0 && skip.indexOf(previous) >= 0 && tries < playList.count; tries++)
                previous = shuffleOrder.previous();
            selectPlaylistItem(playList.rowForId(previous));
        } else {
            selectPlaylistItem(playlistView.previousRowExcluding(skip));
        }
    }
    function playEntry(entryId, play) {
        var result = videoGrid.open(entryId);
        if (result.refused)
            return;
        applyFocusResult(result);
        if (result.load.length > 0) {
            loadTile(result.load[0], entryId, play);
        } else if (play) {
            var slot = videoGrid.slotOf(entryId);
            if (slot >= 0)
                tiles[slot].mediaPlayer.play();
        }
    }
    function loadTile(slot, entryId, play) {
        var row = playList.rowForId(entryId);
        if (row < 0)
            return;
        var item = playList.entryAt(row);
        var tile = tiles[slot];
        tile.failure = "";
        tile.entryId = entryId;
        tile.title = item.title;
        tile.path = item.path;
        if (play)
            tile.mediaPlayer.play();
    }
    function playInSplitView(ids) {
        var result = videoGrid.count === 0 ? videoGrid.start(ids) : videoGrid.add(ids);
        if (result.refused) {
            if (videoGrid.resultingCount(ids) > 4)
                showSplitViewFull();
            return;
        }
        resumeTiles(result.resume);
        for (var i = 0; i < result.load.length; i++)
            loadTile(result.load[i], videoGrid.entryIds[result.load[i]], true);
    }
    function showSplitViewFull() {
        captureSnackbar.message = qsTr("A split view holds up to four videos");
        captureSnackbar.show();
    }
    function endSplitView() {
        var result = videoGrid.end();
        for (var i = 0; i < result.closed.length; i++)
            resetTile(tiles[result.closed[i]]);
        resumeTiles(result.resume);
    }
    function resetTile(tile) {
        tile.failure = "";
        if (tile.mediaPlayer.source.toString() !== "")
            tile.mediaPlayer.stop();
        tile.path = "";
        tile.entryId = -1;
        tile.title = "";
    }
    function resumeTiles(slots) {
        for (var i = 0; i < slots.length; i++)
            tiles[slots[i]].mediaPlayer.play();
    }
    function playingFiles() {
        var slots = [];
        for (var slot = 0; slot < tiles.length; slot++) {
            var player = tiles[slot].mediaPlayer;
            if (player.playbackState === MediaPlayer.PlayingState && !player.isLive)
                slots.push(slot);
        }
        return slots;
    }
    function applyFocusResult(result) {
        var i;
        for (i = 0; result.pause && i < result.pause.length; i++)
            tiles[result.pause[i]].mediaPlayer.pause();
        if (result.resume)
            resumeTiles(result.resume);
        if (result.enterFullScreen)
            mainWindow.visibility = Window.FullScreen;
        else if (result.leaveFullScreen && mainWindow.visibility === Window.FullScreen)
            mainWindow.visibility = Window.Windowed;
    }
    function stopTile(tile) {
        tile.failure = "";
        if (tile.mediaPlayer.source.toString() !== "") {
            tile.mediaPlayer.stop();
            return;
        }
        tileStopped(tile);
    }
    function tileStopped(tile) {
        if (tile.failure !== "" && videoGrid.positionOf(tile.slot) > 0)
            return;
        if (tile.selected)
            pendingSubtitleUrls = [];
        var result = videoGrid.close(tile.slot);
        resetTile(tile);
        resumeTiles(result.resume);
    }
    function tileLoaded(tile) {
        reportLoadedEntry(tile);
        tile.mediaPlayer.playbackRate = appSettings.playbackRate;
        if (appSettings.rememberRecentFiles)
            PlaybackHistory.recordOpened(tile.mediaPlayer.source.toString());
        if (!tile.selected)
            return;
        if (!videoGrid.splitView && promptResumeIfSaved(tile))
            shouldAutoPlay = false;
        var subtitleUrls = pendingSubtitleUrls;
        pendingSubtitleUrls = [];
        for (var i = 0; i < subtitleUrls.length; i++)
            loadSubtitleUrl(subtitleUrls[i]);
        if (shouldAutoPlay) {
            tile.mediaPlayer.play();
            shouldAutoPlay = false;
        }
    }
    function tileEnded(tile) {
        if (!videoGrid.splitView && !tile.mediaPlayer.statsEnabled && hasNextItem)
            nextItem();
    }
    function tileClicked(tile) {
        if (videoGrid.splitView && !videoGrid.focused)
            videoGrid.select(tile.slot);
    }
    function tileDoubleClicked(tile) {
        if (!videoGrid.splitView) {
            toggleFullScreen();
            return;
        }
        applyFocusResult(videoGrid.doubleClick(tile.slot, mainWindow.visibility === Window.FullScreen, playingFiles()));
    }
    function failureText(tile, message) {
        return videoGrid.splitView && tile.title !== "" ? qsTr("%1: %2").arg(tile.title).arg(message) : message;
    }
    function tileFailed(tile, errorString) {
        playList.setUnavailable(tile.entryId, errorString);
        if (videoGrid.splitView)
            tile.failure = errorString;
        playbackErrorDialog.failedTitle = videoGrid.splitView ? tile.title : "";
        playbackErrorDialog.failedPath = tile.path;
        playbackErrorDialog.failedError = errorString;
        playbackErrorDialog.open();
    }
    function tileRtspFailed(tile, kind, message, address) {
        playList.setUnavailable(tile.entryId, message);
        if (videoGrid.splitView)
            tile.failure = message;
        streamSnackbar.kind = kind;
        streamSnackbar.address = address;
        streamSnackbar.message = failureText(tile, message);
        streamSnackbar.show();
    }
    function tileCheckpoint(source, position, duration) {
        if (appSettings.rememberPositions)
            PlaybackHistory.recordPosition(source.toString(), position, duration);
    }
    function closeRemovedTiles() {
        if (!videoGrid.splitView)
            return;
        for (var slot = 0; slot < tiles.length; slot++) {
            var id = videoGrid.entryIds[slot];
            if (id >= 0 && playList.rowForId(id) < 0) {
                var result = videoGrid.entryRemoved(id);
                resetTile(tiles[slot]);
                resumeTiles(result.resume);
            }
        }
    }
    function syncCurrentToSelection() {
        var id = videoGrid.entryIds[videoGrid.selectedSlot];
        if (id < 0 || id === playList.currentId)
            return;
        syncingCurrent = true;
        playList.currentRow = playList.rowForId(id);
        syncingCurrent = false;
    }
    function applyLoadedPlaylist(tag, result) {
        if (!result.ok) {
            if (tag !== "session") {
                captureSnackbar.message = qsTr("Could not open playlist: ") + result.error;
                captureSnackbar.show();
            }
            return {
                "first": -1,
                "positions": []
            };
        }
        if (tag === "replace")
            playList.clear();
        var before = tag.startsWith("before:") ? playList.rowForId(parseInt(tag.substring(7))) : -1;
        var firstIndex = before >= 0 ? before : playList.count;
        var positions = [];
        var items = [];
        var unavailable = 0;
        for (var i = 0; i < result.entries.length; i++) {
            var mediaInfo = getMediaInfo(result.entries[i].path);
            if (mediaInfo) {
                positions.push(firstIndex + items.length);
                items.push({
                    "path": mediaInfo.path,
                    "title": result.entries[i].title ? result.entries[i].title : mediaInfo.name,
                    "durationSec": result.entries[i].durationSec,
                    "group": result.entries[i].group,
                    "logo": result.entries[i].logo,
                    "attributes": result.entries[i].attributes,
                    "available": result.entries[i].available,
                    "reason": result.entries[i].reason
                });
                if (!result.entries[i].available)
                    unavailable++;
            } else {
                positions.push(-1);
            }
        }
        if (items.length > 0)
            playList.insert(firstIndex, items);
        var added = items.length;
        var skipped = result.skippedUnsupported + (result.entries.length - added);
        if (unavailable > 0 || skipped > 0) {
            if (skipped === 0)
                captureSnackbar.message = qsTr("Loaded %1 items, %2 unavailable").arg(added).arg(unavailable);
            else if (unavailable === 0)
                captureSnackbar.message = qsTr("Loaded %1 items, skipped %2 unsupported").arg(added).arg(skipped);
            else
                captureSnackbar.message = qsTr("Loaded %1 items, %2 unavailable, skipped %3 unsupported").arg(added).arg(unavailable).arg(skipped);
            captureSnackbar.show();
        }
        return {
            "first": added > 0 ? firstIndex : -1,
            "positions": positions
        };
    }
    function availableRowNear(row) {
        if (row < 0)
            return -1;
        for (var forward = row; forward < playList.count; forward++) {
            if (playList.entryAt(forward).available)
                return forward;
        }
        for (var backward = row - 1; backward >= 0; backward--) {
            if (playList.entryAt(backward).available)
                return backward;
        }
        return -1;
    }
    function loadNextDroppedPlaylist() {
        if (droppedPlaylists.length > 0)
            PlaylistFiles.load(droppedPlaylists[0].url, supportedMediaExtensions(), "before:" + droppedPlaylists[0].before);
    }
    function handleDroppedUrls(urls, insertRow) {
        var firstFileSet = false;
        var subtitleUrls = [];
        var at = insertRow;
        var follower = at >= 0 ? playList.idAt(at) : -1;
        var waiting = [];
        var queued = droppedPlaylists.slice();
        for (var i = 0; i < urls.length; i++) {
            if (isSubtitleUrl(urls[i])) {
                subtitleUrls.push(urls[i]);
                continue;
            }
            if (isPlaylistUrl(urls[i])) {
                if (at >= 0)
                    waiting.push(urls[i]);
                else
                    PlaylistFiles.load(urls[i], supportedMediaExtensions(), "append");
                continue;
            }
            var mediaInfo = getMediaInfo(urls[i]);
            if (!mediaInfo)
                continue;
            if (at >= 0) {
                playList.insert(at, [{
                        "path": mediaInfo.path,
                        "title": mediaInfo.name
                    }]);
                for (var w = 0; w < waiting.length; w++)
                    queued.push({
                        "url": waiting[w],
                        "before": playList.idAt(at)
                    });
                waiting = [];
                if (videoGrid.count === 0 && !firstFileSet) {
                    firstFileSet = true;
                    playlistPanelOpen = false;
                    selectPlaylistItem(at);
                }
                at++;
                continue;
            }
            addToPlaylist(mediaInfo);
            if (!firstFileSet) {
                playlistPanelOpen = false;
                playList.currentRow = playList.count - 1;
                firstFileSet = true;
            }
        }
        for (var p = 0; p < waiting.length; p++)
            queued.push({
                "url": waiting[p],
                "before": follower
            });
        if (queued.length > droppedPlaylists.length) {
            var idle = droppedPlaylists.length === 0;
            droppedPlaylists = queued;
            if (idle)
                loadNextDroppedPlaylist();
        }
        if (firstFileSet) {
            mainWindow.pendingSubtitleUrls = subtitleUrls;
        } else {
            for (var j = 0; j < subtitleUrls.length; j++)
                loadSubtitleUrl(subtitleUrls[j]);
        }
    }
    function handleGridDrop(urls, x, y) {
        var slot = videoGrid.slotAt(x, y, tileArea.width, tileArea.height);
        var ids = [];
        var subtitleUrls = [];
        for (var i = 0; i < urls.length; i++) {
            if (isSubtitleUrl(urls[i])) {
                subtitleUrls.push(urls[i]);
                continue;
            }
            if (isPlaylistUrl(urls[i])) {
                PlaylistFiles.load(urls[i], supportedMediaExtensions(), "append");
                continue;
            }
            var mediaInfo = getMediaInfo(urls[i]);
            if (mediaInfo)
                ids.push(playList.idAt(addToPlaylist(mediaInfo)));
        }
        if (slot >= 0 && ids.length > 0) {
            var replaced = videoGrid.replace(slot, ids[0]);
            if (replaced.load && replaced.load.length > 0)
                loadTile(slot, ids[0], true);
            ids = ids.slice(1);
        }
        var fitting = ids.slice(0, Math.max(0, 4 - videoGrid.count));
        if (fitting.length > 0)
            playInSplitView(fitting);
        if (ids.length > fitting.length)
            showSplitViewFull();
        var target = slot >= 0 ? tiles[slot] : activeMedia;
        for (var j = 0; j < subtitleUrls.length; j++) {
            if (target.mediaLoaded && target.mediaPlayer.hasVideo)
                target.mediaPlayer.subtitles.loadFile(subtitleUrls[j]);
        }
    }
    function reportRemoved(message, undoable) {
        playlistSnackbar.undoable = undoable;
        playlistSnackbar.message = message;
        playlistSnackbar.show();
    }
    function reportHiddenEntries() {
        if (hiddenWhileNarrowed === 0)
            return;
        captureSnackbar.message = hiddenWhileNarrowed === addedWhileNarrowed ? qsTr("Added %1 items (hidden by the current search)").arg(addedWhileNarrowed) : qsTr("Added %1 items (%2 hidden by the current search)").arg(addedWhileNarrowed).arg(hiddenWhileNarrowed);
        captureSnackbar.show();
        addedWhileNarrowed = 0;
        hiddenWhileNarrowed = 0;
    }
    function reportLoadedEntry(tile) {
        var player = tile.mediaPlayer;
        if (player.mediaLoaded && tile.entryId >= 0)
            playList.setLoaded(tile.entryId, player.duration, player.isLive);
    }
    function promptResumeIfSaved(tile) {
        var player = tile.mediaPlayer;
        var source = player.source.toString();
        if (!appSettings.rememberPositions || source === "" || isStreamUrl(source))
            return false;
        var saved = PlaybackHistory.savedPosition(source);
        if (saved < 0)
            return false;
        if (saved >= player.duration) {
            PlaybackHistory.removePosition(source);
            return false;
        }
        player.pause();
        player.position = saved;
        resumeDialog.positionMs = saved;
        resumeDialog.open();
        return true;
    }
    function saveSession() {
        if (appSettings.restoreLastPlaylist && playList.count > 0)
            PlaylistFiles.save(sessionPlaylistUrl, playList.toVariantList(), playList.currentRow, "session");
        else
            PlaylistFiles.remove(sessionPlaylistUrl);
    }
    function hasMediaUrl(urls) {
        for (var i = 0; i < urls.length; i++) {
            if (!isSubtitleUrl(urls[i]) && !isPlaylistUrl(urls[i]))
                return true;
        }
        return false;
    }
    function isSubtitleUrl(url) {
        var name = url.toString();
        return AppConstants.isSubtitleExtension(name.substring(name.lastIndexOf('.') + 1));
    }
    function loadSubtitleUrl(url) {
        if (!isSubtitleUrl(url))
            return false;
        if (!activeMedia.mediaPlayer.mediaLoaded || !activeMedia.mediaPlayer.hasVideo) {
            captureSnackbar.message = qsTr("Open a video before loading subtitles");
            captureSnackbar.show();
            return true;
        }
        if (!activeMedia.mediaPlayer.subtitles.loadFile(url)) {
            captureSnackbar.message = qsTr("Could not load subtitle file");
            captureSnackbar.show();
        }
        return true;
    }
    function openUrls(urls) {
        var startPlayback = videoGrid.count === 0 || videoGrid.splitView;
        for (var i = 0; i < urls.length; i++) {
            if (isPlaylistUrl(urls[i])) {
                PlaylistFiles.load(urls[i], supportedMediaExtensions(), "append");
                continue;
            }
            var mediaInfo = getMediaInfo(urls[i]);
            if (!mediaInfo)
                continue;
            addToPlaylist(mediaInfo);
            if (startPlayback) {
                playlistPanelOpen = false;
                playList.currentRow = playList.count - 1;
                shouldAutoPlay = true;
                startPlayback = false;
            }
        }
    }

    // Dynamic theme switching - overrides qtquickcontrols2.conf at runtime
    Material.theme: isDarkTheme ? Material.Dark : Material.Light
    flags: Qt.Window | Qt.FramelessWindowHint
    height: Screen.height * 0.75
    minimumHeight: 480
    minimumWidth: 640
    title: activeMedia.path !== "" && activeMedia.title !== "" ? appTitle + " - " + activeMedia.title : appTitle
    visible: true
    width: Screen.width * 0.7

    footer: Loader {
        id: mediaControlsComponentLoader

        active: mainWindow.visibility !== Window.FullScreen

        // Collapse space when inactive
        height: active && item ? item.implicitHeight : 0
        sourceComponent: active ? mediaControlsComponent : null

        // The footer property handles positioning and width

        // Let the loaded MediaControls fill the Loader
        onLoaded: if (item)
            item.anchors.fill = mediaControlsComponentLoader
    }

    onPlaylistOverlayOpenChanged: {
        if (playlistOverlayOpen)
            activeMedia.controlsAreVisible = true;
    }
    onVolumeChanged: appSettings.volume = volume

    Component.onCompleted: {
        isDarkTheme = appSettings.isDarkTheme;
        MediaSession.initialise(mainWindow);
        volume = appSettings.volume;
        for (var i = 0; i < tiles.length; i++) {
            tiles[i].mediaPlayer.playbackRate = appSettings.playbackRate;
            tiles[i].mediaPlayer.preferredAudioLanguage = appSettings.preferredAudioLanguage;
            tiles[i].mediaPlayer.subtitles.preferredLanguage = appSettings.preferredSubtitleLanguage;
            tiles[i].mediaPlayer.subtitles.scale = appSettings.subtitleScale;
        }
        if (appSettings.checkUpdatesOnStartup && !BuildInfo.isDebugBuild) {
            updateDialog.manualCheck = false;
            updates.checkUpdates();
        }
        if (appSettings.restoreLastPlaylist) {
            pendingStartupUrls = InstanceManager.takePendingUrls();
            PlaylistFiles.load(sessionPlaylistUrl, supportedMediaExtensions(), "session");
        } else {
            openUrls(InstanceManager.takePendingUrls());
        }
    }

    Settings {
        id: appSettings

        property bool checkUpdatesOnStartup: true
        property bool isDarkTheme: true
        property real playbackRate: 1.0
        property int playlistPanelWidth: AppConstants.playlistPanelDefaultWidth
        property string preferredAudioLanguage: ""
        property string preferredSubtitleLanguage: ""
        property bool rememberPositions: false
        property bool rememberRecentFiles: false
        property bool restoreLastPlaylist: false
        property string rtspTransport: "auto"
        property bool showChannelLogos: true
        property bool shuffle: false
        property real subtitleScale: 1.0
        property real volume: AppConstants.defaultVolume

        onShowChannelLogosChanged: {
            if (!showChannelLogos)
                LogoProvider.cancelPending();
        }
    }
    TitleBar {
        id: titleBar

        readonly property bool isFullScreen: mainWindow.visibility === Window.FullScreen

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        enabled: opacity > 0
        height: 40
        opacity: isFullScreen ? (controlsVisibleAlias ? 1 : 0) : 1
        splitView: videoGrid.splitView
        targetWindow: mainWindow
        windowTitle: mainWindow.title
        z: 100

        Behavior on opacity {
            NumberAnimation {
                duration: 300
            }
        }

        onAboutRequested: aboutDialog.open()
        onCheckUpdatesRequested: {
            updateDialog.manualCheck = true;
            updates.checkUpdates();
        }
        onEndSplitViewRequested: mainWindow.endSplitView()
        onExitRequested: Qt.quit()
        onOpenFileRequested: fileDialog.open()
        onOpenPlaylistRequested: openPlaylistDialog.open()
        onOpenRecentRequested: function (url) {
            mainWindow.openAndPlay(url);
        }
        onOpenUrlRequested: openUrlDialog.open()
        onRecentFileMissing: function (path) {
            recentSnackbar.missingPath = path;
            recentSnackbar.message = qsTr("File not found: ") + path;
            recentSnackbar.show();
        }
        onSavePlaylistRequested: savePlaylistDialog.open()
        onSettingsRequested: settingsDialog.open()
    }

    // Resize grips (frameless window) — only active when windowed.
    // Edges
    MouseArea {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        cursorShape: Qt.SizeVerCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 4
        z: 102

        onPressed: mainWindow.startSystemResize(Qt.TopEdge)
    }
    MouseArea {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        cursorShape: Qt.SizeVerCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 4
        z: 100

        onPressed: mainWindow.startSystemResize(Qt.BottomEdge)
    }
    MouseArea {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.top: parent.top
        cursorShape: Qt.SizeHorCursor
        enabled: mainWindow.visibility === Window.Windowed
        width: 4
        z: 100

        onPressed: mainWindow.startSystemResize(Qt.LeftEdge)
    }
    MouseArea {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.top: parent.top
        cursorShape: Qt.SizeHorCursor
        enabled: mainWindow.visibility === Window.Windowed
        width: 4
        z: 100

        onPressed: mainWindow.startSystemResize(Qt.RightEdge)
    }
    // Corners (drawn above edges)
    MouseArea {
        anchors.left: parent.left
        anchors.top: parent.top
        cursorShape: Qt.SizeFDiagCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 8
        width: 8
        z: 101

        onPressed: mainWindow.startSystemResize(Qt.LeftEdge | Qt.TopEdge)
    }
    MouseArea {
        anchors.right: parent.right
        anchors.top: parent.top
        cursorShape: Qt.SizeBDiagCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 8
        width: 8
        z: 101

        onPressed: mainWindow.startSystemResize(Qt.RightEdge | Qt.TopEdge)
    }
    MouseArea {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        cursorShape: Qt.SizeBDiagCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 8
        width: 8
        z: 101

        onPressed: mainWindow.startSystemResize(Qt.LeftEdge | Qt.BottomEdge)
    }
    MouseArea {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        cursorShape: Qt.SizeFDiagCursor
        enabled: mainWindow.visibility === Window.Windowed
        height: 8
        width: 8
        z: 101

        onPressed: mainWindow.startSystemResize(Qt.RightEdge | Qt.BottomEdge)
    }
    CustomSnackbar {
        id: captureSnackbar
    }
    CustomSnackbar {
        id: collageSnackbar
    }
    CustomSnackbar {
        id: subtitleSnackbar
    }
    CustomSnackbar {
        id: playlistSnackbar

        property bool undoable: false

        actionText: undoable && playList.canUndoRemove ? qsTr("Undo") : ""

        onActionTriggered: playList.undoRemove()
    }
    CustomSnackbar {
        id: recentSnackbar

        property string missingPath: ""

        actionText: qsTr("Remove from list")

        onActionTriggered: PlaybackHistory.removeRecent(missingPath)
    }
    CustomSnackbar {
        id: streamSnackbar

        property string address: ""
        property string kind: ""

        actionText: kind === "signIn" || kind === "signInNeeded" ? qsTr("Open URL") : (kind === "transport" ? qsTr("Settings") : "")

        onActionTriggered: {
            if (kind === "transport")
                settingsDialog.openPlayback();
            else
                openUrlDialog.openWith(address);
        }
    }
    OpenUrlDialog {
        id: openUrlDialog

        onUrlAccepted: function (url) {
            mainWindow.openAndPlay(url);
        }
    }
    Binding {
        property: "hasMedia"
        target: MediaSession
        value: mainWindow.activeMedia.mediaLoaded
    }
    Binding {
        property: "hasVideo"
        target: MediaSession
        value: mainWindow.activeMedia.mediaPlayer.hasVideo
    }
    Binding {
        property: "playbackStatus"
        target: MediaSession
        value: !mainWindow.activeMedia.mediaLoaded ? "Stopped" : (mainWindow.activeMedia.mediaPlayer.playbackState === MediaPlayer.PlayingState ? "Playing" : (mainWindow.activeMedia.mediaPlayer.playbackState === MediaPlayer.PausedState ? "Paused" : "Stopped"))
    }
    Binding {
        property: "title"
        target: MediaSession
        value: {
            if (!mainWindow.activeMedia.mediaLoaded)
                return "";
            if (mainWindow.activeMedia.mediaPlayer.mediaTitle !== "")
                return mainWindow.activeMedia.mediaPlayer.mediaTitle;
            return mainWindow.activeMedia.title;
        }
    }
    Binding {
        property: "artist"
        target: MediaSession
        value: mainWindow.activeMedia.mediaLoaded ? mainWindow.activeMedia.mediaPlayer.mediaArtist : ""
    }
    Binding {
        property: "album"
        target: MediaSession
        value: mainWindow.activeMedia.mediaLoaded ? mainWindow.activeMedia.mediaPlayer.mediaAlbum : ""
    }
    Binding {
        property: "durationMs"
        target: MediaSession
        value: mainWindow.activeMedia.mediaPlayer.isLive ? 0 : mainWindow.activeMedia.mediaPlayer.duration
    }
    Binding {
        property: "positionMs"
        target: MediaSession
        value: mainWindow.activeMedia.mediaPlayer.position
    }
    Binding {
        property: "canGoNext"
        target: MediaSession
        value: mainWindow.hasNextItem
    }
    Binding {
        property: "canGoPrevious"
        target: MediaSession
        value: mainWindow.hasPreviousItem
    }
    Binding {
        property: "canSeek"
        target: MediaSession
        value: mainWindow.activeMedia.mediaPlayer.seekable && !mainWindow.activeMedia.mediaPlayer.isLive
    }
    Binding {
        property: "volume"
        target: MediaSession
        value: mainWindow.volume
    }
    Binding {
        property: "rate"
        target: MediaSession
        value: mainWindow.activeMedia.mediaPlayer.playbackRate
    }
    Connections {
        function onNowPlayingChanged() {
            MediaSession.setArtwork(mainWindow.activeMedia.mediaPlayer.coverArt);
        }

        target: mainWindow.activeMedia.mediaPlayer
    }
    Connections {
        function onNextRequested() {
            mainWindow.nextItem();
        }
        function onOpenUriRequested(url) {
            mainWindow.openAndPlay(url);
        }
        function onPauseRequested() {
            mainWindow.activeMedia.mediaPlayer.pause();
        }
        function onPlayPauseRequested() {
            if (mainWindow.activeMedia.mediaPlayer.playbackState === MediaPlayer.PlayingState)
                mainWindow.activeMedia.mediaPlayer.pause();
            else
                mainWindow.activeMedia.mediaPlayer.play();
        }
        function onPlayRequested() {
            mainWindow.activeMedia.mediaPlayer.play();
        }
        function onPreviousRequested() {
            mainWindow.previousItem();
        }
        function onQuitRequested() {
            Qt.quit();
        }
        function onRaiseRequested() {
            if (miniPlayerWindow.visible) {
                miniPlayerWindow.raise();
                miniPlayerWindow.requestActivate();
            } else {
                mainWindow.show();
                mainWindow.raise();
                mainWindow.requestActivate();
            }
        }
        function onSeekRequested(positionMs) {
            mainWindow.activeMedia.mediaPlayer.position = positionMs;
        }
        function onStopRequested() {
            mainWindow.activeMedia.stop();
        }

        target: MediaSession
    }
    GoToTimeDialog {
        id: goToTimeDialog

        parent: miniPlayerWindow.visible ? miniPlayerWindow.contentItem : mainWindow.contentItem
        player: mainWindow.activeMedia.mediaPlayer
    }
    ResumeDialog {
        id: resumeDialog

        parent: miniPlayerWindow.visible ? miniPlayerWindow.contentItem : mainWindow.contentItem

        onResumeChosen: mainWindow.activeMedia.mediaPlayer.play()
        onStartOverChosen: {
            PlaybackHistory.removePosition(mainWindow.activeMedia.mediaPlayer.source.toString());
            mainWindow.activeMedia.mediaPlayer.position = 0;
            mainWindow.activeMedia.mediaPlayer.play();
        }
    }
    DropChoiceDialog {
        id: dropChoiceDialog

        parent: mainWindow.contentItem

        onReplaceChosen: function (urls) {
            mainWindow.handleDroppedUrls(urls, -1);
        }
        onSplitViewChosen: function (urls) {
            mainWindow.handleGridDrop(urls, -1, -1);
        }
    }
    ShuffleOrder {
        id: shuffleOrder

        enabled: appSettings.shuffle

        onEnabledChanged: {
            if (enabled)
                reset(playlistView.playableIds(), playList.currentId);
        }
    }
    Connections {
        function onAddedEntriesHidden(added, hidden) {
            mainWindow.addedWhileNarrowed += added;
            mainWindow.hiddenWhileNarrowed += hidden;
            Qt.callLater(mainWindow.reportHiddenEntries);
        }
        function onPlayableEntriesChanged() {
            if (appSettings.shuffle)
                shuffleOrder.setCandidates(playlistView.playableIds());
        }
        function onVisibleEntriesChanged() {
            if (appSettings.shuffle)
                shuffleOrder.setCandidates(playlistView.playableIds());
        }

        target: playlistView
    }
    Connections {
        function onPathChanged() {
            if (resumeDialog.opened)
                resumeDialog.close();
        }

        target: mainWindow.activeMedia
    }
    Connections {
        function onChanged() {
            playList.setTileEntries(videoGrid.splitView ? mainWindow.tileEntryIds() : []);
            mainWindow.syncCurrentToSelection();
        }

        target: videoGrid
    }
    Connections {
        function onCountChanged() {
            Qt.callLater(mainWindow.closeRemovedTiles);
        }

        target: playList
    }
    Connections {
        function onLoaded(tag, result) {
            if (tag === "session") {
                mainWindow.restoringSession = true;
                var restored = mainWindow.applyLoadedPlaylist(tag, result);
                var restoredCurrent = result.currentIndex >= 0 && result.currentIndex < restored.positions.length ? restored.positions[result.currentIndex] : -1;
                restoredCurrent = mainWindow.availableRowNear(restoredCurrent);
                if (restoredCurrent >= 0)
                    playList.currentRow = restoredCurrent;
                mainWindow.restoringSession = false;
                var startupUrls = mainWindow.pendingStartupUrls;
                mainWindow.pendingStartupUrls = [];
                var firstPending = playList.count;
                mainWindow.openUrls(startupUrls);
                if (playList.count > firstPending)
                    mainWindow.selectPlaylistItem(firstPending);
                return;
            }
            var loaded = mainWindow.applyLoadedPlaylist(tag, result);
            if (tag.startsWith("before:")) {
                mainWindow.droppedPlaylists = mainWindow.droppedPlaylists.slice(1);
                mainWindow.loadNextDroppedPlaylist();
            }
            if (loaded.first < 0)
                return;
            var loadedCurrent = result.currentIndex >= 0 && result.currentIndex < loaded.positions.length ? loaded.positions[result.currentIndex] : -1;
            var start = mainWindow.availableRowNear(tag === "replace" && loadedCurrent >= 0 ? loadedCurrent : loaded.first);
            if (start < loaded.first)
                return;
            if (tag === "replace" || tag === "open" || videoGrid.count === 0) {
                mainWindow.playlistPanelOpen = false;
                mainWindow.selectPlaylistItem(start);
            }
        }
        function onSaved(tag, ok) {
            if (tag === "save" || tag === "save-with-passwords") {
                captureSnackbar.message = ok ? qsTr("Playlist saved") : qsTr("Could not save playlist");
                captureSnackbar.show();
            }
        }

        target: PlaylistFiles
    }
    Connections {
        function onAboutToQuit() {
            for (var i = 0; i < mainWindow.tiles.length; i++)
                mainWindow.tiles[i].mediaPlayer.checkpoint();
            mainWindow.saveSession();
        }

        target: Qt.application
    }
    Connections {
        function onErrorOccurred(message) {
            subtitleSnackbar.message = message;
            subtitleSnackbar.show();
        }
        function onScaleChanged() {
            appSettings.subtitleScale = mainWindow.activeMedia.mediaPlayer.subtitles.scale;
        }

        target: mainWindow.activeMedia.mediaPlayer.subtitles
    }
    Connections {
        function onFrameCaptured(success, path) {
            if (success) {
                captureSnackbar.message = "Frame captured: " + path;
            } else {
                captureSnackbar.message = "Error: " + path;
            }
            captureSnackbar.show();
        }

        target: mainWindow.activeMedia.mediaPlayer
    }
    Connections {
        function onUrlsPending() {
            mainWindow.openUrls(InstanceManager.takePendingUrls());
            if (!miniPlayerWindow.visible) {
                mainWindow.raise();
                mainWindow.requestActivate();
            }
        }

        target: InstanceManager
    }
    Connections {
        function onCollageFinished(successCount, failCount) {
            if (successCount > 0) {
                collageSnackbar.message = successCount + " collage(s) created successfully";
            } else {
                collageSnackbar.message = "Collage creation failed";
            }
            collageSnackbar.show();
        }

        target: collage
    }

    // About dialog
    Dialog {
        id: aboutDialog

        anchors.centerIn: parent
        bottomPadding: 20
        leftPadding: 28
        modal: true
        rightPadding: 28
        topPadding: 20
        width: 420

        background: Rectangle {
            border.color: Material.dividerColor
            border.width: 1
            color: Material.background
            radius: 10
        }
        footer: Item {
            implicitHeight: 60

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                color: Material.dividerColor
                height: 1
            }
            Button {
                id: aboutCloseButton

                Material.background: Material.accent
                Material.foreground: Material.theme === Material.Dark ? "#000000" : "#FFFFFF"
                Material.roundedScale: Material.SmallScale
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Close")

                onClicked: aboutDialog.close()
            }
        }
        header: Item {
            implicitHeight: 52

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 28
                anchors.right: parent.right
                anchors.rightMargin: 28
                anchors.verticalCenter: parent.verticalCenter
                color: Material.foreground
                font.pixelSize: 16
                font.weight: Font.DemiBold
                text: qsTr("About")
            }
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                color: Material.dividerColor
                height: 1
            }
        }

        ColumnLayout {
            spacing: 8
            width: parent.width

            Image {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredHeight: 72
                Layout.preferredWidth: 72
                Layout.topMargin: 4
                fillMode: Image.PreserveAspectFit
                smooth: true
                source: "qrc:/assets/images/icon.png"
                sourceSize: Qt.size(144, 144)
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 4
                color: Material.foreground
                font.pixelSize: 20
                font.weight: Font.DemiBold
                text: appTitle
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                color: Material.foreground
                font.pixelSize: 12
                opacity: 0.6
                text: qsTr("Version %1").arg(Qt.application.version)
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                Layout.topMargin: 12
                color: Material.foreground
                font.pixelSize: 13
                horizontalAlignment: Text.AlignHCenter
                opacity: 0.85
                text: qsTr("A simple audio and video player")
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                color: Material.foreground
                font.pixelSize: 11
                opacity: 0.5
                text: BuildInfo.ffmpegVersion
                    ? qsTr("Built with Qt %1 and FFmpeg %2").arg(BuildInfo.qtVersion).arg(BuildInfo.ffmpegVersion)
                    : qsTr("Built with Qt %1").arg(BuildInfo.qtVersion)
            }
        }
    }

    // If an error occurs with the video/audio
    Dialog {
        id: playbackErrorDialog

        property string failedError: ""
        property string failedPath: ""
        property string failedTitle: ""

        anchors.centerIn: parent
        bottomPadding: 20
        leftPadding: 24
        modal: true
        rightPadding: 24
        topPadding: 20
        width: 460

        background: Rectangle {
            border.color: Material.dividerColor
            border.width: 1
            color: Material.background
            radius: 10
        }
        footer: Item {
            implicitHeight: 60

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                color: Material.dividerColor
                height: 1
            }
            Button {
                id: playbackCloseButton

                Material.background: Material.accent
                Material.foreground: Material.theme === Material.Dark ? "#000000" : "#FFFFFF"
                Material.roundedScale: Material.SmallScale
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Close")

                onClicked: playbackErrorDialog.close()
            }
        }
        header: Item {
            implicitHeight: 52

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 24
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                color: Material.foreground
                font.pixelSize: 16
                font.weight: Font.DemiBold
                text: qsTr("Playback Error")
            }
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                color: Material.dividerColor
                height: 1
            }
        }

        RowLayout {
            spacing: 16
            width: parent.width

            Text {
                Layout.alignment: Qt.AlignTop
                color: Material.color(Material.Red)
                font.family: materialSymbolsOutlined.name
                font.pixelSize: 36
                text: "\ue000"
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    color: Material.foreground
                    font.pixelSize: 14
                    text: playbackErrorDialog.failedTitle !== "" ? qsTr("Unable to play %1.").arg(playbackErrorDialog.failedTitle) : qsTr("Unable to play this file.")
                    wrapMode: Text.WordWrap
                }
                Text {
                    Layout.fillWidth: true
                    color: Material.foreground
                    font.pixelSize: 12
                    opacity: 0.7
                    text: qsTr("The format may not be supported.")
                    wrapMode: Text.WordWrap
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    Layout.topMargin: 6
                    color: Material.dividerColor
                    opacity: 0.5
                }
                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    color: Material.foreground
                    elide: Text.ElideMiddle
                    font.family: "monospace"
                    font.pixelSize: 11
                    opacity: 0.7
                    text: PlaybackUtils.displayAddress(playbackErrorDialog.failedPath)
                }
                Text {
                    Layout.fillWidth: true
                    color: Material.color(Material.Red)
                    font.pixelSize: 11
                    opacity: 0.85
                    text: playbackErrorDialog.failedError
                    visible: playbackErrorDialog.failedError !== ""
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
    Collage {
        id: collage
    }
    Updates {
        id: updates

        onCheckFailed: function (errorMessage) {
            const wasManual = updateDialog.manualCheck;
            updateDialog.manualCheck = false;
            if (!wasManual)
                return;
            updateDialog.errorMessage = errorMessage;
            updateDialog.checkState = "failed";
            updateDialog.open();
        }
        onUpToDate: function (currentVersion) {
            const wasManual = updateDialog.manualCheck;
            updateDialog.manualCheck = false;
            if (!wasManual)
                return;
            updateDialog.currentVersion = currentVersion;
            updateDialog.checkState = "upToDate";
            updateDialog.open();
        }
        onUpdateAvailable: function (currentVersion, latestVersion, releaseUrl) {
            updateDialog.currentVersion = currentVersion;
            updateDialog.latestVersion = latestVersion;
            updateDialog.releaseUrl = releaseUrl;
            updateDialog.checkState = "available";
            updateDialog.open();
            updateDialog.manualCheck = false;
        }
    }
    Dialog {
        id: updateDialog

        property string checkState: "upToDate"
        property string currentVersion: ""
        property string errorMessage: ""
        property string latestVersion: ""
        property bool manualCheck: false
        property url releaseUrl

        anchors.centerIn: parent
        bottomPadding: 20
        leftPadding: 24
        modal: true
        rightPadding: 24
        topPadding: 20
        width: 460

        background: Rectangle {
            border.color: Material.dividerColor
            border.width: 1
            color: Material.background
            radius: 10
        }
        footer: Item {
            implicitHeight: 60

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                color: Material.dividerColor
                height: 1
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Button {
                    Material.roundedScale: Material.SmallScale
                    text: qsTr("Later")
                    visible: updateDialog.checkState === "available"

                    onClicked: updateDialog.reject()
                }
                Button {
                    id: updatePrimaryButton

                    Material.background: Material.accent
                    Material.foreground: Material.theme === Material.Dark ? "#000000" : "#FFFFFF"
                    Material.roundedScale: Material.SmallScale
                    text: updateDialog.checkState === "available" ? qsTr("View Release") : qsTr("Close")

                    onClicked: {
                        if (updateDialog.checkState === "available") {
                            updateDialog.accept();
                        } else {
                            updateDialog.close();
                        }
                    }
                }
            }
        }
        header: Item {
            implicitHeight: 52

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 24
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                color: Material.foreground
                font.pixelSize: 16
                font.weight: Font.DemiBold
                text: {
                    if (updateDialog.checkState === "available")
                        return qsTr("Update Available");
                    if (updateDialog.checkState === "upToDate")
                        return qsTr("No Updates");
                    return qsTr("Update Check Failed");
                }
            }
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                color: Material.dividerColor
                height: 1
            }
        }

        onAccepted: {
            if (checkState === "available")
                Qt.openUrlExternally(releaseUrl);
        }

        RowLayout {
            spacing: 16
            width: parent.width

            Text {
                Layout.alignment: Qt.AlignTop
                color: {
                    if (updateDialog.checkState === "available")
                        return Material.accent;
                    if (updateDialog.checkState === "upToDate")
                        return Material.color(Material.Green);
                    return Material.color(Material.Red);
                }
                font.family: materialSymbolsOutlined.name
                font.pixelSize: 36
                text: {
                    if (updateDialog.checkState === "available")
                        return "\ue923"; // update
                    if (updateDialog.checkState === "upToDate")
                        return "\ue86c"; // check_circle
                    return "\ue000"; // error
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    color: Material.foreground
                    font.pixelSize: 14
                    text: {
                        if (updateDialog.checkState === "available")
                            return qsTr("A new version of %1 is available.").arg(appTitle);
                        if (updateDialog.checkState === "upToDate")
                            return qsTr("You're on the latest version.");
                        return qsTr("Could not check for updates.");
                    }
                    wrapMode: Text.WordWrap
                }
                GridLayout {
                    Layout.topMargin: 6
                    columnSpacing: 16
                    columns: 2
                    rowSpacing: 4
                    visible: updateDialog.checkState === "available"

                    Text {
                        color: Material.foreground
                        font.pixelSize: 12
                        opacity: 0.6
                        text: qsTr("Current:")
                    }
                    Text {
                        color: Material.foreground
                        font.family: "monospace"
                        font.pixelSize: 12
                        text: updateDialog.currentVersion
                    }
                    Text {
                        color: Material.foreground
                        font.pixelSize: 12
                        opacity: 0.6
                        text: qsTr("Latest:")
                    }
                    Text {
                        color: Material.accent
                        font.family: "monospace"
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        text: updateDialog.latestVersion
                    }
                }
                Text {
                    Layout.fillWidth: true
                    color: Material.foreground
                    font.pixelSize: 12
                    opacity: 0.6
                    text: qsTr("Current version: %1").arg(updateDialog.currentVersion)
                    visible: updateDialog.checkState === "upToDate"
                }
                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    color: Material.foreground
                    font.pixelSize: 12
                    opacity: 0.7
                    text: updateDialog.errorMessage
                    visible: updateDialog.checkState === "failed"
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
    SettingsDialog {
        id: settingsDialog

        audioOutput: mainWindow.activeMedia.audioOutput
        checkUpdatesOnStartup: appSettings.checkUpdatesOnStartup
        isDarkTheme: mainWindow.isDarkTheme
        mediaPlayer: mainWindow.activeMedia.mediaPlayer
        rememberPositions: appSettings.rememberPositions
        rememberRecentFiles: appSettings.rememberRecentFiles
        restoreLastPlaylist: appSettings.restoreLastPlaylist
        rtspTransport: appSettings.rtspTransport
        showChannelLogos: appSettings.showChannelLogos

        onCheckUpdatesOnStartupToggled: function (enabled) {
            appSettings.checkUpdatesOnStartup = enabled;
        }
        onDefaultSpeedChanged: function (speed) {
            appSettings.playbackRate = speed;
        }
        onClearHistoryRequested: {
            PlaybackHistory.clear();
            PlaylistFiles.remove(mainWindow.sessionPlaylistUrl);
            LogoProvider.clearCache();
            captureSnackbar.message = qsTr("History cleared");
            captureSnackbar.show();
        }
        onRememberPositionsToggled: function (enabled) {
            appSettings.rememberPositions = enabled;
        }
        onRememberRecentFilesToggled: function (enabled) {
            appSettings.rememberRecentFiles = enabled;
        }
        onRestoreLastPlaylistToggled: function (enabled) {
            appSettings.restoreLastPlaylist = enabled;
        }
        onRtspTransportSelected: function (transport) {
            appSettings.rtspTransport = transport;
        }
        onShowChannelLogosToggled: function (enabled) {
            appSettings.showChannelLogos = enabled;
        }
        onPreferredAudioLanguageEdited: function (language) {
            appSettings.preferredAudioLanguage = language;
            for (var i = 0; i < mainWindow.tiles.length; i++)
                mainWindow.tiles[i].mediaPlayer.preferredAudioLanguage = language;
        }
        onPreferredSubtitleLanguageEdited: function (language) {
            appSettings.preferredSubtitleLanguage = language;
            for (var i = 0; i < mainWindow.tiles.length; i++)
                mainWindow.tiles[i].mediaPlayer.subtitles.preferredLanguage = language;
        }
        onThemeToggled: function (isDark) {
            mainWindow.isDarkTheme = isDark;
            appSettings.isDarkTheme = isDark;
        }
    }
    DropArea {
        anchors.fill: parent

        onDropped: function (drop) {
            if (!drop.urls || drop.urls.length === 0)
                return;
            if (videoGrid.splitView) {
                mainWindow.handleGridDrop(drop.urls, drop.x - tileArea.x, drop.y - tileArea.y);
            } else if (videoGrid.count === 1 && !miniPlayerWindow.visible && mainWindow.hasMediaUrl(drop.urls)) {
                dropChoiceDialog.urls = drop.urls;
                dropChoiceDialog.open();
            } else {
                mainWindow.handleDroppedUrls(drop.urls, -1);
            }
        }
    }
    FileDialog {
        id: openPlaylistDialog

        nameFilters: [AppConstants.getPlaylistExtensionsFilter(), qsTr("All files (*)")]
        title: qsTr("Open Playlist")

        onAccepted: PlaylistFiles.load(selectedFile, mainWindow.supportedMediaExtensions(), "replace")
    }
    FileDialog {
        id: savePlaylistDialog

        defaultSuffix: "m3u8"
        fileMode: FileDialog.SaveFile
        nameFilters: [AppConstants.getPlaylistExtensionsFilter()]
        title: qsTr("Save Playlist")

        onAccepted: {
            if (playList.hasPasswords()) {
                savePasswordsDialog.file = selectedFile;
                savePasswordsDialog.open();
            } else {
                PlaylistFiles.save(selectedFile, playList.toVariantList(), playList.currentRow, "save");
            }
        }
    }
    Dialog {
        id: savePasswordsDialog

        property url file

        anchors.centerIn: parent
        modal: true
        parent: Overlay.overlay
        title: qsTr("Save Playlist")
        width: Math.min(480, mainWindow.width - 48)

        footer: DialogButtonBox {
            Button {
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
                flat: true
                text: qsTr("Cancel")
            }
            Button {
                DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
                flat: true
                text: qsTr("Save without passwords")

                onClicked: {
                    savePasswordsDialog.close();
                    PlaylistFiles.save(savePasswordsDialog.file, playList.toVariantList(), playList.currentRow, "save");
                }
            }
            Button {
                DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
                flat: true
                text: qsTr("Save with passwords")

                onClicked: {
                    savePasswordsDialog.close();
                    confirmPasswordsDialog.file = savePasswordsDialog.file;
                    confirmPasswordsDialog.open();
                }
            }
        }

        Text {
            color: Material.foreground
            text: qsTr("This playlist contains passwords. Save them in the file?")
            width: savePasswordsDialog.availableWidth
            wrapMode: Text.WordWrap
        }
    }
    Dialog {
        id: confirmPasswordsDialog

        property url file
        readonly property string fileName: decodeURIComponent(file.toString().substring(file.toString().lastIndexOf("/") + 1))

        anchors.centerIn: parent
        modal: true
        parent: Overlay.overlay
        title: qsTr("Save Passwords")
        width: Math.min(480, mainWindow.width - 48)

        footer: DialogButtonBox {
            Button {
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
                flat: true
                text: qsTr("Save with passwords")
            }
            Button {
                id: confirmPasswordsCancel

                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
                flat: true
                text: qsTr("Cancel")
            }
        }

        Text {
            color: Material.foreground
            text: qsTr("The passwords will be written to %1 as plain text. Anyone who can read the file can use them. Save with passwords?").arg(confirmPasswordsDialog.fileName)
            width: confirmPasswordsDialog.availableWidth
            wrapMode: Text.WordWrap
        }

        onAccepted: PlaylistFiles.save(file, playList.toVariantList(), playList.currentRow, "save-with-passwords")
        onOpened: confirmPasswordsCancel.forceActiveFocus()
    }
    FileDialog {
        id: fileDialog

        currentFolder: StandardPaths.standardLocations(StandardPaths.DownloadLocation)[0]
        nameFilters: ["All files (*)"]
        parentWindow: miniPlayerWindow.visible ? miniPlayerWindow : mainWindow

        onAccepted: {
            if (loadSubtitleUrl(selectedFile))
                return;
            var mediaInfo = getMediaInfo(selectedFile);
            if (!mediaInfo)
                return;
            addToPlaylist(mediaInfo);
            mainWindow.playlistPanelOpen = false;
            playList.currentRow = playList.count - 1;
        }
    }
    TileGrid {
        id: videoGrid
    }
    Item {
        id: tileArea

        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: mainWindow.visibility === Window.FullScreen ? parent.top : titleBar.bottom

        MediaComponent {
            id: tile0

            focus: selected
            grid: videoGrid
            host: mainWindow
            path: ""
            slot: 0
        }
        MediaComponent {
            id: tile1

            focus: selected
            grid: videoGrid
            host: mainWindow
            path: ""
            slot: 1
        }
        MediaComponent {
            id: tile2

            focus: selected
            grid: videoGrid
            host: mainWindow
            path: ""
            slot: 2
        }
        MediaComponent {
            id: tile3

            focus: selected
            grid: videoGrid
            host: mainWindow
            path: ""
            slot: 3
        }

        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Space"

            onActivated: {
                // Play/Pause
                if (mainWindow.activeMedia.path === "" && playList.currentRow >= 0) {
                    mainWindow.selectPlaylistItem(playList.currentRow);
                } else if (mainWindow.activeMedia.mediaPlayer.playbackState === MediaPlayer.PlayingState) {
                    mainWindow.activeMedia.mediaPlayer.pause();
                } else {
                    mainWindow.activeMedia.mediaPlayer.play();
                }
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Left"

            onActivated: {
                // Seek backward
                mainWindow.activeMedia.mediaPlayer.position = Math.max(0, mainWindow.activeMedia.mediaPlayer.position - AppConstants.seekStep);
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Right"

            onActivated: {
                // Seek forward
                mainWindow.activeMedia.mediaPlayer.position = Math.min(mainWindow.activeMedia.mediaPlayer.duration, mainWindow.activeMedia.mediaPlayer.position + AppConstants.seekStep);
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && (mainWindow.activeMedia.isVideo || nerdStats.visible)
            sequence: "I"

            onActivated: nerdStats.visible = !nerdStats.visible
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.isVideo && mainWindow.activeMedia.mediaPlayer.subtitles.tracks.length > 0
            sequence: "V"

            onActivated: mainWindow.showOsd(qsTr("Subtitles: ") + mainWindow.activeMedia.mediaPlayer.subtitles.cycleTrack())
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaPlayer.audioTracks.length > 1
            sequence: "B"

            onActivated: mainWindow.showOsd(qsTr("Audio: ") + mainWindow.activeMedia.mediaPlayer.cycleAudioTrack())
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaPlayer.subtitles.activeTrackId !== ""
            sequence: "G"

            onActivated: mainWindow.showOsd(qsTr("Subtitle delay: ") + AppConstants.formatDelay(mainWindow.activeMedia.mediaPlayer.subtitles.adjustDelay(-AppConstants.subtitleDelayStep)))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaPlayer.subtitles.activeTrackId !== ""
            sequence: "H"

            onActivated: mainWindow.showOsd(qsTr("Subtitle delay: ") + AppConstants.formatDelay(mainWindow.activeMedia.mediaPlayer.subtitles.adjustDelay(AppConstants.subtitleDelayStep)))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Ctrl+Up"

            onActivated: mainWindow.changeVolume(AppConstants.volumeStep)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Ctrl+Down"

            onActivated: mainWindow.changeVolume(-AppConstants.volumeStep)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "M"

            onActivated: {
                mainWindow.activeMedia.audioOutput.muted = !mainWindow.activeMedia.audioOutput.muted;
                mainWindow.showOsd(mainWindow.activeMedia.audioOutput.muted ? qsTr("Muted") : qsTr("Unmuted"));
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.isVideo && !miniPlayerWindow.visible
            sequence: "F"

            onActivated: mainWindow.toggleFullScreen()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && (mainWindow.playlistOverlayOpen || mainWindow.visibility === Window.FullScreen || videoGrid.focused || (playlistPanel.visible && playlistView.searchText !== ""))
            sequence: "Esc"

            onActivated: {
                if (playlistPanel.visible && playlistView.searchText !== "")
                    playlistView.searchText = "";
                else if (mainWindow.playlistOverlayOpen)
                    mainWindow.playlistPanelOpen = false;
                else if (videoGrid.focused)
                    mainWindow.applyFocusResult(videoGrid.escape(mainWindow.visibility === Window.FullScreen));
                else
                    mainWindow.visibility = Window.Windowed;
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && videoGrid.splitView
            sequence: "1"

            onActivated: mainWindow.applyFocusResult(videoGrid.pressPosition(1, mainWindow.playingFiles()))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && videoGrid.splitView
            sequence: "2"

            onActivated: mainWindow.applyFocusResult(videoGrid.pressPosition(2, mainWindow.playingFiles()))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && videoGrid.splitView
            sequence: "3"

            onActivated: mainWindow.applyFocusResult(videoGrid.pressPosition(3, mainWindow.playingFiles()))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && videoGrid.splitView
            sequence: "4"

            onActivated: mainWindow.applyFocusResult(videoGrid.pressPosition(4, mainWindow.playingFiles()))
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled
            sequence: "Ctrl+L"

            onActivated: mainWindow.togglePlaylistPanel()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: !mainWindow.dialogOpen
            sequence: "Ctrl+F"

            onActivated: {
                if (mainWindow.playlistOverlay)
                    mainWindow.playlistPanelOpen = true;
                playlistPanel.focusSearch();
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaLoaded
            sequence: "["

            onActivated: mainWindow.changeSpeed(-1)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaLoaded
            sequence: "]"

            onActivated: mainWindow.changeSpeed(1)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaLoaded
            sequence: "="

            onActivated: mainWindow.changeSpeed(0)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.isVideo && mainWindow.activeMedia.mediaLoaded
            sequence: "E"

            onActivated: mainWindow.activeMedia.mediaPlayer.stepFrame(1)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.isVideo && mainWindow.activeMedia.mediaLoaded
            sequence: "Shift+E"

            onActivated: mainWindow.activeMedia.mediaPlayer.stepFrame(-1)
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaPlayer.chapters.length > 0
            sequence: "Shift+N"

            onActivated: {
                var title = mainWindow.activeMedia.mediaPlayer.nextChapter();
                if (title !== "")
                    mainWindow.showOsd(qsTr("Chapter: ") + title);
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.activeMedia.mediaPlayer.chapters.length > 0
            sequence: "Shift+P"

            onActivated: {
                var title = mainWindow.activeMedia.mediaPlayer.previousChapter();
                if (title !== "")
                    mainWindow.showOsd(qsTr("Chapter: ") + title);
            }
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.hasNextItem
            sequence: "N"

            onActivated: mainWindow.nextItem()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: mainWindow.shortcutsEnabled && mainWindow.hasPreviousItem
            sequence: "P"

            onActivated: mainWindow.previousItem()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: !mainWindow.dialogOpen && mainWindow.activeMedia.mediaLoaded
            sequence: "Ctrl+T"

            onActivated: goToTimeDialog.open()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: !mainWindow.dialogOpen
            sequence: "Ctrl+O"

            onActivated: fileDialog.open()
        }
        Shortcut {
            context: Qt.ApplicationShortcut
            enabled: !mainWindow.dialogOpen && !miniPlayerWindow.visible
            sequence: "Ctrl+N"

            onActivated: openUrlDialog.open()
        }
    }
    PlaylistModel {
        id: playList

        audioExtensions: AppConstants.audioExtensions
    }
    PlaylistView {
        id: playlistView

        source: playList
    }
    Rectangle {
        id: loadingScreen

        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: mainWindow.visibility === Window.FullScreen ? parent.top : titleBar.bottom
        color: Material.background
        visible: !videoGrid.splitView && mainWindow.activeMedia.path !== "" && !mainWindow.activeMedia.mediaLoaded && !mainWindow.activeMedia.hasError
        z: 50

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 16

            BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                running: loadingScreen.visible
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                color: Material.foreground
                font.pixelSize: 16
                text: qsTr("Loading...")
            }
        }
    }
    MouseArea {
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        anchors.bottom: playlistPanel.bottom
        anchors.left: parent.left
        anchors.right: playlistPanel.left
        anchors.top: playlistPanel.top
        visible: mainWindow.playlistOverlayOpen && !playlistPanel.narrow
        z: 60

        onClicked: mainWindow.playlistPanelOpen = false
    }
    PlaylistPanel {
        id: playlistPanel

        anchors.bottom: parent.bottom
        anchors.bottomMargin: mainWindow.visibility === Window.FullScreen ? fullscreenMediaControlsComponentLoader.height : 0
        anchors.right: parent.right
        anchors.top: mainWindow.visibility === Window.FullScreen && !overlay ? parent.top : titleBar.bottom
        collageTarget: collage
        narrow: overlay && mainWindow.width < AppConstants.playlistNarrowWindowWidth
        overlay: mainWindow.playlistOverlay
        playList: playList
        playlistView: playlistView
        showLogos: appSettings.showChannelLogos
        shuffleEnabled: appSettings.shuffle
        tileGrid: videoGrid
        visible: overlay ? mainWindow.playlistPanelOpen : true
        width: !overlay || narrow ? parent.width : Math.max(AppConstants.playlistPanelMinWidth, Math.min(appSettings.playlistPanelWidth, mainWindow.width * AppConstants.playlistPanelMaxFraction))
        z: overlay ? 60 : 0

        onCloseRequested: mainWindow.playlistPanelOpen = false
        onSaveRequested: savePlaylistDialog.open()
        onShowLogosToggled: function (enabled) {
            appSettings.showChannelLogos = enabled;
        }
        onWidthRequested: function (requestedWidth) {
            appSettings.playlistPanelWidth = Math.round(Math.max(AppConstants.playlistPanelMinWidth, Math.min(requestedWidth, mainWindow.width * AppConstants.playlistPanelMaxFraction)));
        }

        onItemSelected: function (path, name) {
            if (appSettings.shuffle)
                shuffleOrder.setCurrent(playList.currentId);
            if (mainWindow.syncingCurrent)
                return;
            if (mainWindow.restoringSession) {
                if (!mainWindow.isStreamUrl(path))
                    mainWindow.playEntry(playList.currentId, false);
                return;
            }
            mainWindow.playEntry(playList.currentId, true);
        }
        onSplitViewRequested: function (ids) {
            mainWindow.playInSplitView(ids);
        }
        onShuffleToggled: function (enabled) {
            appSettings.shuffle = enabled;
        }
        onEntriesRemoved: function (count) {
            mainWindow.reportRemoved(qsTr("Removed %1 items").arg(count), true);
        }
        onPlayEntryRequested: function (sourceRow) {
            mainWindow.selectPlaylistItem(sourceRow);
        }
        onRemoveDuplicatesRequested: {
            var count = playList.removeDuplicates();
            if (count > 0)
                mainWindow.reportRemoved(qsTr("Removed %1 duplicates").arg(count), true);
            else
                mainWindow.reportRemoved(qsTr("No duplicates found"), false);
        }
        onUrlsDropped: function (urls, sourceRow) {
            mainWindow.handleDroppedUrls(urls, sourceRow);
        }
    }
    
    NerdStatsOverlay {
        id: nerdStats
        
        anchors.top: mainWindow.visibility === Window.FullScreen ? parent.top : titleBar.bottom
        anchors.left: parent.left
        anchors.margins: 20
        z: 90
        
        audioOutput: mainWindow.activeMedia.audioOutput
        hasVideo: mainWindow.activeMedia.isVideo
        maximumHeight: tileArea.height - 40
        player: mainWindow.activeMedia.mediaPlayer
        videoOutput: mainWindow.activeMedia.videoOutput
    }
    
    Component {
        id: mediaControlsComponent

        MediaControlsComponent {
            id: controlBar

            audioOutput: mainWindow.activeMedia.audioOutput
            collageTarget: collage
            implicitHeight: 90
            mediaLoaded: mainWindow.activeMedia.mediaLoaded
            miniPlayerActive: miniPlayerWindow.visible
            nerdStatsActive: nerdStats.visible
            player: mainWindow.activeMedia.mediaPlayer
            hasNextTrack: mainWindow.hasNextItem
            hasPreviousTrack: mainWindow.hasPreviousItem
            playlistCount: playList.count
            media: mainWindow.activeMedia
            playlistCurrentIndex: playList.currentRow
            splitView: videoGrid.splitView
            playlistOpen: mainWindow.playlistPanelOpen
            videoOutput: mainWindow.activeMedia.videoOutput

            onContainsMouseChanged: mainWindow.mediaControlsContainsMouse = containsMouse
            onNerdStatsToggleRequested: nerdStats.visible = !nerdStats.visible
            onMiniPlayerRequested: {
                if (videoGrid.splitView)
                    return;
                var px = mainWindow.x + mainWindow.width - miniPlayerWindow.width - 20;
                var py = mainWindow.y + mainWindow.height - miniPlayerWindow.height - 60;
                miniPlayerWindow.x = Math.max(0, Math.min(px, Screen.width - miniPlayerWindow.width));
                miniPlayerWindow.y = Math.max(0, Math.min(py, Screen.height - miniPlayerWindow.height));
                miniPlayerWindow.visible = true;
                mainWindow.activeMedia.mediaPlayer.videoOutput = miniPlayerWindow.miniVideoOutput;
                mainWindow.hide();
            }
            onChapterJumped: function (title) {
                if (title !== "")
                    mainWindow.showOsd(qsTr("Chapter: ") + title);
            }
            onGoToTimeRequested: goToTimeDialog.open()
            onNextTrack: mainWindow.nextItem()
            onPlaylistToggleRequested: mainWindow.togglePlaylistPanel()
            onPreviousTrack: mainWindow.previousItem()
        }
    }
    MiniPlayerWindow {
        id: miniPlayerWindow

        audioOutput: mainWindow.activeMedia.audioOutput
        mediaPlayer: mainWindow.activeMedia.mediaPlayer

        onCloseRequested: Qt.quit()
        onRestoreRequested: mainWindow.exitMiniPlayer()
    }

    // --- Loader for FULLSCREEN mode ---
    Loader {
        id: fullscreenMediaControlsComponentLoader

        active: mainWindow.visibility === Window.FullScreen
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        enabled: opacity > 0
        height: item ? item.implicitHeight : 0
        opacity: controlsVisibleAlias ? 1 : 0
        sourceComponent: mediaControlsComponent
        z: 100

        Behavior on opacity {
            NumberAnimation {
                duration: 300
            }
        }

        onLoaded: if (item)
            item.anchors.fill = fullscreenMediaControlsComponentLoader
    }
    FontLoader {
        id: materialSymbolsOutlined

        source: "qrc:/assets/fonts/MaterialSymbolsOutlined.ttf"
    }
}
