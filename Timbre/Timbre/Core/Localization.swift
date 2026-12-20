import Foundation
import Observation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case english
    case simplifiedChinese

    var id: String { rawValue }

    @MainActor
    var displayName: String {
        switch self {
        case .system: L10n.tr("Follow System")
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        Self.resolve(self, preferredLanguages: preferredLanguages)
    }

    static func resolve(_ selection: AppLanguage, preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch selection {
        case .english:
            return .en
        case .simplifiedChinese:
            return .zhHans
        case .system:
            guard let first = preferredLanguages.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  first.hasPrefix("zh") else {
                return .en
            }
            return .zhHans
        }
    }
}

enum ResolvedLanguage: String, Equatable, Sendable {
    case en
    case zhHans
}

private enum SharedLanguageMirror {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var current: ResolvedLanguage = AppLanguage.resolve(
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: LanguageManager.storageKey) ?? "") ?? .system
    )

    static func get() -> ResolvedLanguage {
        lock.withLock { current }
    }

    static func set(_ value: ResolvedLanguage) {
        lock.withLock { current = value }
    }
}

@MainActor @Observable
final class LanguageManager {
    nonisolated static let shared = LanguageManager(defaults: .standard, syncsGlobalMirror: true)
    nonisolated static let storageKey = "appLanguage"

    var selection: AppLanguage {
        get {
            access(keyPath: \.selection)
            return storedSelection
        }
        set {
            guard storedSelection != newValue else { return }
            withMutation(keyPath: \.selection) {
                storedSelection = newValue
            }
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
            syncMirrorIfNeeded()
        }
    }

    private var systemLocaleRevision = 0

    @ObservationIgnored private nonisolated(unsafe) var storedSelection: AppLanguage
    @ObservationIgnored private nonisolated(unsafe) let defaults: UserDefaults
    @ObservationIgnored private nonisolated(unsafe) let preferredLanguagesOverride: [String]?
    @ObservationIgnored private nonisolated(unsafe) let syncsGlobalMirror: Bool
    @ObservationIgnored private nonisolated(unsafe) var localeObserver: NSObjectProtocol?

    nonisolated convenience init(defaults: UserDefaults = .standard, preferredLanguages: [String]? = nil) {
        self.init(defaults: defaults, preferredLanguages: preferredLanguages, syncsGlobalMirror: false)
    }

    private nonisolated init(defaults: UserDefaults = .standard, preferredLanguages: [String]? = nil, syncsGlobalMirror: Bool) {
        self.defaults = defaults
        self.preferredLanguagesOverride = preferredLanguages
        self.syncsGlobalMirror = syncsGlobalMirror

        let storedRaw = defaults.string(forKey: Self.storageKey) ?? ""
        let initial = AppLanguage(rawValue: storedRaw) ?? .system
        self.storedSelection = initial

        if syncsGlobalMirror {
            SharedLanguageMirror.set(initial.resolve(preferredLanguages: preferredLanguages ?? Locale.preferredLanguages))
        }

        if preferredLanguages == nil {
            localeObserver = NotificationCenter.default.addObserver(
                forName: NSLocale.currentLocaleDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.systemLocaleRevision &+= 1
                    self.syncMirrorIfNeeded()
                }
            }
        }
    }

    deinit {
        if let observer = localeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var resolved: ResolvedLanguage {
        _ = systemLocaleRevision
        return selection.resolve(preferredLanguages: preferredLanguagesOverride ?? Locale.preferredLanguages)
    }

    var effectiveLocale: Locale {
        Locale(identifier: resolved == .zhHans ? "zh-Hans" : "en")
    }

    func setLanguage(_ language: AppLanguage) {
        if selection != language {
            selection = language
        } else {
            defaults.set(language.rawValue, forKey: Self.storageKey)
            syncMirrorIfNeeded()
        }
    }

    private nonisolated func syncMirrorIfNeeded() {
        guard syncsGlobalMirror else { return }
        let storedRaw = defaults.string(forKey: Self.storageKey) ?? ""
        let currentSelection = AppLanguage(rawValue: storedRaw) ?? .system
        let resolvedValue = currentSelection.resolve(preferredLanguages: preferredLanguagesOverride ?? Locale.preferredLanguages)
        SharedLanguageMirror.set(resolvedValue)
    }
}

extension EnvironmentValues {
    @MainActor @Entry var languageManager: LanguageManager = .shared
}

enum L10n {
    @MainActor
    static var resolved: ResolvedLanguage {
        LanguageManager.shared.resolved
    }

    @MainActor
    static var locale: Locale {
        LanguageManager.shared.effectiveLocale
    }

    @MainActor
    static func tr(_ key: String) -> String {
        translate(key, for: LanguageManager.shared.resolved)
    }

    @MainActor
    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = translate(key, for: LanguageManager.shared.resolved)
        return String(format: format, locale: LanguageManager.shared.effectiveLocale, arguments: args)
    }

    static func trNonisolated(_ key: String) -> String {
        translate(key, for: SharedLanguageMirror.get())
    }

    static func trNonisolated(_ key: String, _ args: CVarArg...) -> String {
        let lang = SharedLanguageMirror.get()
        let format = translate(key, for: lang)
        let loc = Locale(identifier: lang == .zhHans ? "zh-Hans" : "en")
        return String(format: format, locale: loc, arguments: args)
    }

    private static func translate(_ key: String, for language: ResolvedLanguage) -> String {
        switch language {
        case .en:
            return key
        case .zhHans:
            return zhHansTable[key] ?? key
        }
    }

    // MARK: - Formatting & Domain Helpers

    @MainActor
    static func songCount(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "1 song" : "\(count) songs"
        case .zhHans:
            return "\(count) 首歌曲"
        }
    }

    @MainActor
    static func queueCount(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "1 queue" : "\(count) queues"
        case .zhHans:
            return "\(count) 个队列"
        }
    }

    @MainActor
    static func albumCount(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "1 album" : "\(count) albums"
        case .zhHans:
            return "\(count) 张专辑"
        }
    }

    @MainActor
    static func addSongsCount(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "Add 1 Song" : "Add \(count) Songs"
        case .zhHans:
            return "添加 \(count) 首歌曲"
        }
    }

    @MainActor
    static func playCount(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "1 play" : "\(count) plays"
        case .zhHans:
            return "\(count) 次播放"
        }
    }

    @MainActor
    static func playUnit(_ count: Int) -> String {
        switch resolved {
        case .en:
            return count == 1 ? "play" : "plays"
        case .zhHans:
            return "次播放"
        }
    }

    @MainActor
    static func listeningDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        switch resolved {
        case .en:
            return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
        case .zhHans:
            return minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分钟" : "\(minutes) 分钟"
        }
    }

    @MainActor
    static func formatDateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }

    @MainActor
    static func formatRelativeDate(_ date: Date) -> String {
        date.formatted(Date.RelativeFormatStyle(presentation: .named).locale(locale))
    }

    @MainActor
    static func displayArtist(_ artist: String) -> String {
        artist == "Unknown Artist" ? tr("Unknown Artist") : artist
    }

    @MainActor
    static func displayAlbum(_ album: String) -> String {
        album == "Unknown Album" ? tr("Unknown Album") : album
    }

    @MainActor
    static func displayRootName(_ root: LibraryRoot) -> String {
        guard root.kind == .appFolder else { return root.name }
        return tr("Music Folder")
    }

    @MainActor
    static func displayQueueName(_ name: String) -> String {
        guard resolved == .zhHans else { return name }
        if name == "Songs" {
            return tr("Songs")
        }
        if name == "Stats" {
            return tr("Stats")
        }
        if name.hasPrefix("Queue "), let number = Int(name.dropFirst(6)), number > 0 {
            return "队列 \(number)"
        }
        if name.hasPrefix("Artist: ") {
            return "艺人：\(name.dropFirst(8))"
        }
        if name.hasPrefix("Album: ") {
            return "专辑：\(name.dropFirst(7))"
        }
        if name.hasPrefix("Genre: ") {
            return "曲风：\(name.dropFirst(7))"
        }
        if name.hasPrefix("Keyword: ") {
            return "关键词：\(name.dropFirst(9))"
        }
        if name.hasPrefix("Search ("), let sepRange = name.range(of: "): ") {
            let extName = name[name.index(name.startIndex, offsetBy: 8)..<sepRange.lowerBound]
            let query = name[sepRange.upperBound...]
            return "搜索 (\(extName))：\(query)"
        }
        return name
    }

    @MainActor
    static func eqPresetName(_ name: String?) -> String {
        guard let name else { return tr("Custom") }
        return tr(name)
    }

    @MainActor
    static func precisionDisplay(_ techInfo: AudioTechnicalInfo?) -> String {
        guard let techInfo else { return tr("Loading…") }
        guard let bitDepth = techInfo.bitDepth, bitDepth > 0 else { return tr("N/A") }
        return resolved == .zhHans ? "\(bitDepth) 位" : "\(bitDepth)-bit"
    }

    @MainActor
    static func frequencyDisplay(_ techInfo: AudioTechnicalInfo?) -> String {
        guard let techInfo else { return tr("Loading…") }
        return techInfo.frequencyDisplay == "N/A" ? tr("N/A") : techInfo.frequencyDisplay
    }

    @MainActor
    static func bitRateDisplay(_ techInfo: AudioTechnicalInfo?) -> String {
        guard let techInfo else { return tr("Loading…") }
        return techInfo.bitRateDisplay == "N/A" ? tr("N/A") : techInfo.bitRateDisplay
    }

    @MainActor
    static func channelsDisplay(_ techInfo: AudioTechnicalInfo?) -> String {
        guard let techInfo else { return tr("Loading…") }
        guard let channels = techInfo.channels, channels > 0 else { return tr("N/A") }
        if resolved == .zhHans {
            switch channels {
            case 1: return "1 声道（单声道）"
            case 2: return "2 声道（立体声）"
            default: return "\(channels) 声道"
            }
        }
        return techInfo.channelsDisplay
    }

    @MainActor
    static func fileSizeDisplay(_ techInfo: AudioTechnicalInfo?, fallbackBytes: Int64) -> String {
        let bytes = techInfo?.fileSize ?? fallbackBytes
        guard bytes > 0 else { return tr("N/A") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Simplified Chinese Dictionary

    nonisolated static let zhHansTable: [String: String] = [
        // Language Switcher
        "Follow System": "跟随系统",
        "Language": "语言",

        // Common Actions & Alerts
        "OK": "好",
        "Cancel": "取消",
        "Done": "完成",
        "Close": "关闭",
        "Save": "保存",
        "Add": "添加",
        "Create": "创建",
        "Rename": "重命名",
        "Rename…": "重命名…",
        "Delete": "删除",
        "Remove": "移除",
        "Retry": "重试",
        "Reset": "重置",
        "Start": "开始",
        "More": "更多",
        "Show": "显示",
        "Show as Rows": "按行显示",
        "Show as Columns": "按列显示",
        "Name": "名称",
        "N/A": "暂无",
        "Loading…": "正在读取…",
        "Show in Finder": "在Finder中显示",
        "Add to…": "添加至…",
        "Go to": "前往",

        // Navigation, Tabs & Sidebar
        "Folders": "文件夹",
        "Folder": "文件夹",
        "Library": "资料库",
        "Queues": "队列",
        "Stats": "统计",
        "Settings": "设置",
        "Track": "音轨",
        "Songs": "歌曲",
        "Albums": "专辑",
        "Artists": "艺人",
        "Playlists": "歌单",
        "Playlist": "歌单",
        "All Playlists": "全部歌单",
        "Favourites": "我的最爱",
        "New Playlist": "新建歌单",
        "Check for Updates": "检查更新",
        "Check for Updates…": "检查更新…",
        "Update available": "有可用更新",
        "Find Songs": "搜索歌曲",
        "Rescan Library": "重新扫描资料库",
        "View": "视图",
        "Playback": "播放",
        
        // Desktop Lyrics
        "Desktop Lyrics": "桌面歌词",
        "Show Desktop Lyrics": "显示桌面歌词",
        "Lock Mouse Click-Through": "锁定鼠标穿透",
        "Show Next Line / Translation": "显示下一行 / 翻译",
        "Alignment": "对齐方式",
        "Left": "左对齐",
        "Right": "右对齐",
        "Font Size": "字体大小",
        "Width": "宽度",
        "Reset Position": "重置位置",
        "Lock": "锁定",
        "Lock Desktop Lyrics": "锁定桌面歌词",
        "Unlock Desktop Lyrics": "解锁桌面歌词",
        "Animation": "显示动画",
        "LyricFade": "淡入淡出",
        "LyricSlideUp": "向上滑入",
        "LyricPop": "微弹缩放",
        "LyricSoftFocus": "柔焦切入",
        "LyricDualFlip": "双行翻转",
        "LyricDualFade": "双行渐隐",
        "LyricDualSlideUp": "双行上滑",

        // Built-in & Metadata Fallbacks
        "Music Folder": "音乐文件夹",
        "Unknown Artist": "未知艺人",
        "Unknown Album": "未知专辑",

        // Playback Error Alert
        "Playback Problem": "播放出错",
        "Playback stopped: %@ songs in a row could not be played.": "播放已停止：连续 %@ 首歌曲无法播放。",
        "“%@” could not be played.": "无法播放“%@”。",
        "This song": "此歌曲",

        // FoldersView & Cloud Sheets
        "Add Music Folder Back": "重新添加音乐文件夹",
        "Reading %@ of %@ songs…": "正在读取第 %@ / %@ 首歌曲…",
        "Looking for music…": "正在查找音乐…",
        "Rescan": "重新扫描",
        "Add Folder": "添加文件夹",
        "Remove Folder": "移除文件夹",
        "Play Folder": "播放文件夹",
        "Restore Removed Subfolders (%@)": "恢复已移除的子文件夹 (%@)",
        "Remove “%@” from your library?": "要从资料库中移除“%@”吗？",
        "Remove from Library": "从资料库移除",
        "Its songs leave your library, playlists and queues.": "其中的歌曲将从资料库、歌单和队列中移除。",
        "Its songs leave your library, playlists and queues. The files themselves are not deleted.": "其中的歌曲将从资料库、歌单和队列中移除，但不会删除磁盘上的原始文件。",
        "Couldn’t Add Folder": "无法添加文件夹",
        "No Music Here": "暂无音乐",
        "Songs you add to this folder appear after a rescan.": "添加到此文件夹的歌曲将在重新扫描后显示。",
        "Destination": "保存位置",
        "Folder Name": "文件夹名称",
        "Location": "目标位置",
        "Choose Folder…": "选择文件夹…",
        "Add saved folder to Library": "将保存的文件夹添加到资料库",
        "Edit": "编辑",

        // Songs, Albums, Artists, Playlists, TrackRow
        "Title": "标题",
        "Artist": "艺人",
        "Album": "专辑",
        "Album Artist": "专辑艺人",
        "Year": "年份",
        "Recently Added": "最近添加",
        "Genre": "曲风",
        "Keyword": "关键词",
        "Clear Filter": "清除筛选",
        "Close Search": "关闭搜索",
        "Hide": "隐藏",
        "Enable": "启用",
        "Enable (%@)": "启用 (%@)",
        "No Songs Yet": "暂无歌曲",
        "Add a folder in Settings to build your library.": "在“设置”中添加文件夹以建立你的资料库。",
        "Sort": "排序",
        "Sort By": "排序方式",
        "No Albums Yet": "暂无专辑",
        "Albums appear once your library has songs.": "当资料库中有歌曲时，专辑会显示在这里。",
        "No Artists Yet": "暂无艺人",
        "Artists appear once your library has songs.": "当资料库中有歌曲时，艺人会显示在这里。",
        "Rename Playlist": "重命名歌单",
        "Nothing Here Yet": "暂无内容",
        "Touch and hold a song, album or folder to add it.": "长按或右键点击歌曲、专辑或文件夹即可添加到此处。",
        "Enter a name for the playlist.": "请输入歌单名称。",
        "Reorder %@": "调整 %@ 的顺序",
        "Custom Order": "自定义顺序",
        "Name (A–Z)": "名称 (A–Z)",
        "Name (Z–A)": "名称 (Z–A)",
        "Date Modified": "修改日期",
        "Most Played": "播放最多",
        "Least Played": "播放最少",
        "Play Count": "播放次数",
        "Ascending": "升序",
        "Descending": "降序",
        "Play Next": "插播",
        "Add to Queue": "添加到当前队列",
        "Add to Another Queue": "添加到其他队列",
        "Play in New Queue": "在新队列中播放",
        "Song Info": "歌曲信息",
        "Add to Playlist": "添加到歌单",
        "Remove from Favourites": "取消喜欢",
        "Add to Favourites": "添加到我喜欢",
        "Play": "播放",
        "Shuffle": "随机播放",
        "Pause": "暂停",

        // Song Info Sheet
        "Song Unavailable": "歌曲不可用",
        "This song is no longer in your library.": "此歌曲已不在你的资料库中。",
        "Cover & Metadata": "封面与元数据",
        "Choose from Photos…": "从相册选择…",
        "Choose Image File…": "选择图片文件…",
        "Metadata saved": "元数据已保存",
        "Quick Search": "快速搜索",
        "File & Playback Info": "文件与播放信息",
        "Precision": "位深",
        "Frequency": "采样率",
        "Bit Rate": "比特率",
        "File Size": "文件大小",
        "Length": "时长",
        "Sound Tracks": "声道",
        "Time Added": "添加时间",
        "Time Edited": "修改时间",
        "Last Played": "上次播放",
        "Never": "从未播放",
        "Played Times": "播放次数",

        // StatsView
        "Recent": "最近播放",
        "Plays": "播放次数",
        "Not Lately": "久未播放",
        "Nothing Played Yet": "暂无播放记录",
        "No Plays Yet": "暂无播放统计",
        "Nothing Neglected": "没有久未播放的歌曲",
        "Everything Played": "所有歌曲均已播放过",
        "Songs appear here a few seconds after they start playing.": "歌曲开始播放几秒后会显示在这里。",
        "A song counts as played once you have listened to half of it.": "收听超过歌曲时长的一半后将计为一次播放。",
        "Songs you have not listened to for %@ days appear here.": "超过 %@ 天未听的歌曲会显示在这里。",
        "Every song in your library has been played at least once.": "资料库中的每首歌曲都至少播放过一次。",
        "Most Played First": "按播放最多排序",
        "Least Played First": "按播放最少排序",
        "Order": "排序方式",
        "listened": "累计收听",
        "never played": "从未播放",

        // Player, Queue, Lyrics, EQ, Sleep Timer
        "Lyrics": "歌词",
        "Queue": "队列",
        "View Queue": "查看队列",
        "Equalizer": "均衡器",
        "Sleep Timer": "睡眠定时",
        "Show lyrics": "显示歌词",
        "Favourite": "喜欢",
        "Song options": "歌曲选项",
        "Playing": "正在播放",
        "Nothing Playing": "暂无播放内容",
        "Pick a song from your library.": "从资料库中选择一首歌曲。",
        "%@ of %@": "第 %@ / %@ 首",
        "Previous": "上一首",
        "Play or Pause": "播放或暂停",
        "Next": "下一首",
        "Repeat": "循环播放",
        "Open Now Playing": "打开正在播放",
        "Not Playing": "未在播放",
        "Pick a song from your library": "从资料库中选择歌曲",
        "New Queue": "新建队列",
        "This queue is empty. Tap a song in your library to fill it.": "此队列为空，在资料库中轻点歌曲即可加入播放。",
        "No queue available": "暂无队列",
        "No queue available, Tap a song in your library to start one.": "暂无队列，在资料库中轻点歌曲即可开始播放。",
        "Missing song": "找不到歌曲",
        "Remove from Queue": "从队列移除",
        "Clear This Queue": "清空此队列",
        "Remove every song from “%@”?": "确定要移除“%@”中的所有歌曲吗？",
        "Clear Queue": "清空队列",
        "Rename Queue": "重命名队列",
        "Empty": "空",
        "%@ · %@ at %@": "%@ · %@ (%@)",
        "Delete Queue": "删除队列",
        "Switch to Queue": "切换到此队列",
        "Remove from Playlist": "从歌单移除",
        "Rename Playlist…": "重命名歌单…",
        "Delete Playlist": "删除歌单",
        "Delete “%@”?": "确定要删除“%@”吗？",
        "This playlist will be removed. Your songs stay in your library.": "此歌单将被删除，歌曲仍会保留在你的资料库中。",
        "Add Songs": "添加歌曲",
        "Add Songs…": "添加歌曲…",
        "Search songs to add": "搜索要添加的歌曲",
        "Added": "已添加",
        "Add songs below, or right-click any song, album, or folder to add it to this playlist.": "点击下方按钮添加歌曲，或右键点击任意歌曲、专辑或文件夹将其添加到此歌单。",
        "Right-click any song to add it to your favourites.": "右键点击任意歌曲将其添加到我的最爱。",
        "No matching songs": "没有匹配的歌曲",
        "Playlist name": "歌单名称",
        "Queue name": "队列名称",
        "Give your playlist a name.": "为你的歌单起一个名字。",
        "Choose a new name for this playlist.": "为此歌单输入新名称。",
        "Choose a new name for this queue.": "为此队列输入新名称。",
        "Includes %@": "将包含 %@",
        "At least one queue is required": "至少需要保留一个队列",
        "No Lyrics": "暂无歌词",
        "Import a .lrc or .txt file for this song, or put one with the same name next to it.": "为此歌曲导入 .lrc 或 .txt 文件，或将同名歌词文件放在音频文件旁。",
        "Import from File…": "从文件导入…",
        "Lyrics Options": "歌词选项",
        "Remove Imported Lyrics": "移除已导入的歌词",
        "Couldn’t Import Lyrics": "无法导入歌词",
        "From the file you imported": "来自已导入的文件",
        "From a file next to the song": "来自同目录下的歌词文件",
        "From the song’s tags": "来自音频内嵌标签",
        "Preset": "预设",
        "Custom": "自定义",
        "Flat": "平坦",
        "Bass Boost": "低音增强",
        "Treble Boost": "高音增强",
        "Rock": "摇滚",
        "Pop": "流行",
        "Jazz": "爵士",
        "Classical": "古典",
        "Vocal": "人声",
        "%@ hertz": "%@ 赫兹",
        "Preamp %@ dB": "前置增益 %@ dB",
        "Cancel Timer": "取消定时",
        "Stop playing after": "在以下时间后停止播放",
        "%@ minutes": "%@ 分钟",
        "End of current song": "当前歌曲播放结束后",
        "Stops in %@": "将在 %@ 后停止",
        "Stops at the end of this song": "将在当前歌曲结束后停止",

        // Update Sheet & Service
        "Software Update": "软件更新",
        "Checking for updates…": "正在检查更新…",
        "Current version: %@": "当前版本：%@",
        "Timbre is Up to Date": "Timbre 已是最新版本",
        "Version %@ is the latest available release.": "当前版本 %@ 已是最新发布版本。",
        "Check Again": "重新检查",
        "Open Release Page": "打开发布页面",
        "Update Available": "发现新版本",
        "Download & Install Update": "下载并安装更新",
        "Skip Version": "跳过此版本",
        "Downloading Update…": "正在下载更新…",
        "Downloading %@…": "正在下载 %@…",
        "installer": "安装包",
        "Installing Update…": "正在安装更新…",
        "Replacing application bundle and relaunching Timbre %@…": "正在替换应用并重新启动 Timbre %@…",
        "Ready to Install": "准备安装",
        "Update verified and ready.": "更新校验通过，已准备就绪。",
        "Install & Relaunch": "安装并重启",
        "Update Error": "更新出错",
        "Release Notes": "更新说明",
        "No release notes provided.": "暂无更新说明。",
        "Received an invalid response from GitHub.": "从 GitHub 收到了无效的响应。",
        "Update server returned HTTP %@.": "更新服务器返回 HTTP %@。",
        "Could not parse release version tag “%@”.": "无法解析发布版本标签“%@”。",
        "No macOS disk image (.dmg) was attached to release %@.": "发布版本 %@ 未附带 macOS 磁盘映像 (.dmg)。",
        "SHA-256 verification failed (expected %@…, got %@…).": "SHA-256 校验失败（预期 %@…，实际 %@…）。",
        "This build is sandboxed and cannot replace itself automatically. Use \"Open Release Page\" or install the DMG build from GitHub Releases.": "当前构建处于沙盒环境中，无法自动替换应用。请使用“打开发布页面”或从 GitHub Releases 下载 DMG 安装。",
        "Invalid installer file or application bundle path.": "无效的安装包文件或应用路径。",
        "Move Timbre to your Applications folder first, then try updating again.": "请先将 Timbre 移至“应用程序”文件夹，然后再尝试更新。",
        "Failed to launch updater helper (errno %@).": "无法启动更新辅助程序 (errno %@)。",
        "Could not decode %@.": "无法解码 %@。",
        "Downloaded %@, but could not open it automatically. Use \"Open Release Page\" to install manually.": "已下载 %@，但无法自动打开。请使用“打开发布页面”手动安装。",

        // Errors (Library, CloudSources, Lyrics)
        "That location is already in your library.": "该位置已在你的资料库中。",
        "That folder is already inside an existing library folder.": "该文件夹已位于现有资料库文件夹内。",
        "That file could not be read as lyrics text.": "无法将该文件读取为歌词文本。",
        "Invalid server response.": "服务器返回了无效响应。",
        "Invalid download response.": "下载响应无效。",

        // Cloud Lyrics & Local Folder Matching (v1.2.3)
        "Lyrics Search": "歌词搜索",
        "Search online lyrics for playing songs.": "搜索正在播放歌曲的在线歌词。",
        "Search Online…": "在线搜索…",
        "Search Cloud Lyrics": "在线搜索歌词",
        "Matched from song folder": "匹配自歌曲所在文件夹",
        "Save lyrics to song folder": "保存歌词到歌曲文件夹",
        "Saved lyrics to song folder.": "已将歌词保存到歌曲文件夹。",
        "Also save lyrics to song folder": "同时保存歌词到歌曲文件夹",
        "The song’s folder cannot be modified.": "无法写入歌曲所在的文件夹。",
        "Lyrics Action Failed": "歌词操作失败",
        "Couldn’t Save Lyrics": "无法保存歌词",
        "Couldn’t Search Lyrics": "无法搜索歌词",
        "Search": "搜索",
        "Use Lyrics": "使用歌词",
        "Include Translation": "包含翻译",
        "Auto": "自动",
        "Synced": "逐行同步",
        "Built-in lyrics search uses LRCLIB, Kugou, NetEase, and QQMusic.": "内置歌词搜索支持 LRCLIB、酷狗、网易云音乐和 QQ 音乐。",
        "Syllable Synced": "逐字同步",
        "Plain": "纯文本",
        "Instrumental": "纯音乐",
        "Translated": "含翻译",
        "No Lyrics Found Online": "未找到在线歌词",
        "Try editing the title or artist above, or switch lyrics source.": "可尝试修改上方歌名或歌手，或切换歌词来源。",
        "Searching…": "正在搜索…",
        "Select a result to preview": "选择一条结果以预览",
        "Preview": "预览",
        "Try Again": "重试",
        "Enter a song title or artist to search.": "请输入歌名或歌手后再搜索。",
        "Lyrics service is busy. Try again in %@s.": "歌词服务繁忙，请在 %@ 秒后重试。",
        "Lyrics service rate limited. Please try again shortly.": "歌词服务请求过于频繁，请稍后再试。",
        "Lyrics provider “%@” is unavailable.": "歌词提供方“%@”当前不可用。",
        "Some sources could not be reached.": "部分来源暂时无法访问。",

        // Settings & Appearance Overhaul
        "Settings…": "设置…",
        "Light": "浅色",
        "Dark": "深色",
        "Obsidian": "曜石黑",
        "Midnight": "午夜蓝",
        "Warm Charcoal": "暖炭灰",
        "Forest Night": "森夜绿",
        "Paper": "米白纸",
        "Mist": "薄雾蓝",
        "Blossom": "樱花粉",
        "Coral": "珊瑚橙",
        "Ocean": "海洋蓝",
        "Emerald": "翡翠绿",
        "Amethyst": "紫水晶",
        "Amber": "琥珀黄",
        "Rose": "玫瑰红",
        "Monochrome": "黑白灰",
        "Appearance": "外观",
        "Theme Mode": "主题模式",
        "Background Color": "背景颜色",
        "Custom Background Color": "自定义背景颜色",
        "Accent": "强调色",
        "Custom Accent Color": "自定义强调色",
        "Custom Text Color": "自定义文字颜色",
        "Text Color": "文字颜色",
        "Background Image": "背景图片",
        "Custom image active": "已启用自定义图片",
        "None": "无",
        "Image Visibility": "图片可见度",
        "Window Background Opacity": "窗口背景不透明度",
        "Follow Main": "跟随主背景",
        "Sidebar Background Color": "侧边栏背景颜色",
        "Custom Sidebar Color": "自定义侧边栏颜色",
        "Hex Color": "十六进制颜色",
        "Hue": "色相",
        "Saturation": "饱和度",
        "Brightness": "亮度",
        "Sidebar Opacity": "侧边栏不透明度",
        "Reset to Default": "恢复默认",
        "General": "通用",
        "Updates": "更新",
        "Version": "版本",
        "Couldn’t Import Background Image": "无法导入背景图片",
        "The selected image file is empty.": "所选图片文件为空。",
        "The selected image could not be loaded.": "无法加载所选图片。",

        // Wave A: Deletion, Paths, Toasts, Appearance Polish, Audio Output, Lyrics Upgrades
        "File Name": "文件名",
        "Remove “%@”?": "要移除“%@”吗？",
        "Remove %@?": "要移除%@吗？",
        "Delete…": "删除…",
        "Remove from Library…": "从资料库移除…",
        "Move to Trash": "移到废纸篓",
        "Delete from Device": "从设备删除",
        "Moved to Trash": "已移到废纸篓",
        "Deleted from device": "已从设备删除",
        "Removed from library": "已从资料库移除",
        "Couldn’t Delete": "无法删除",
        "Its song leaves your library, playlists and queues.": "该歌曲将从资料库、歌单和队列中移除。",
        "Moves the file to the Trash.": "将文件移到废纸篓。",
        "Moves the folder and all its contents to the Trash.": "将文件夹及其所有内容移到废纸篓。",
        "The built-in music folder cannot be deleted from disk.": "内置音乐文件夹无法从磁盘删除。",
        "The file or folder could not be found on disk.": "在磁盘上找不到该文件或文件夹。",
        "Undo": "撤销",
        "Playing next": "已设为下一首播放",
        "Added to queue": "已添加到队列",
        "Added to playlist": "已添加到歌单",
        "Added to favourites": "已添加到我喜欢",
        "Removed from favourites": "已从我喜欢移除",
        "Cleared queue": "已清空队列",
        "Removed from queue": "已从队列移除",
        "Removed from playlist": "已从歌单移除",
        "Background Blur": "背景模糊",
        "Low Contrast Warning": "低对比度警告",
        "Current text or accent color may be hard to read against the background.": "当前文字或强调色在背景上可能较难辨认。",
        "Auto-fix Contrast": "自动修复对比度",
        "Compact": "紧凑",
        "Medium": "适中",
        "Large": "大号",
        "Leading": "左对齐",
        "Center": "居中",
        "Lyrics Size": "歌词字号",
        "Lyrics Alignment": "歌词对齐",
        "Sync to current line": "回到当前歌词",
        "Audio Output": "音频输出",
        "Mute": "静音",
        "Unmute": "取消静音",
        "Volume": "音量",

        // Wave B: Command Palette, Desktop Shortcuts, Drag & Drop, Mini Window, Visual Polish
        "Actions": "操作",
        "Now Playing": "正在播放",
        "Quick Jump": "快速跳转",
        "Quick Jump…": "快速跳转…",
        "Jump to songs, albums, artists, playlists, queues, or actions…": "跳转到歌曲、专辑、艺人、歌单、队列或操作…",
        "Try another keyword to jump to songs, albums, artists, or actions.": "请尝试其他关键词以跳转到歌曲、专辑、艺人或操作。",
        "Navigate": "选择",
        "Open": "打开",
        "Esc to close": "按 Esc 关闭",
        "Switched to %@": "已切换到 %@",
        "Rescanning library…": "正在重新扫描资料库…",
        "Toggle Lyrics Panel": "切换歌词面板",
        "Toggle Queue Panel": "切换队列面板",
        "Mini Player": "迷你播放器",
        "Expand Artwork": "展开封面",
        "Collapse Artwork": "收起封面",
        "Show Artwork": "显示封面",
        "Open Main Window": "打开主窗口",
        "Seek Backward 10s": "快退 10 秒",
        "Seek Forward 10s": "快进 10 秒",
        "Volume Up": "增大音量",
        "Volume Down": "减小音量",
        "Volume: %@": "音量：%@",
        "Muted": "已静音",
        "Unmuted": "已取消静音",
        "Drop folders or audio files to add to Timbre": "拖放文件夹或音频文件以添加到 Timbre",
        "Added folder “%@”": "已添加文件夹“%@”",
        "Added and playing %@": "已添加并播放 %@",
        "Playing %@": "正在播放 %@",
        "Insights": "洞察",
        "Library Explored": "资料库探索度",
        "Top Artists": "常听艺人",
        "Top Albums": "常听专辑",

        // Multi-Select Batch Tag Editing
        "Select": "选择",
        "Select All": "全选",
        "Deselect All": "取消全选",
        "%@ selected": "已选 %@ 项",
        "Edit Tags…": "编辑标签…",
        "Edit Tags": "编辑标签",
        "Edit All Songs' Tags…": "编辑全部歌曲标签…",
        "Editing %@ songs": "正在编辑 %@ 首歌曲",
        "Title, genre, and cover art are preserved.": "将保留原有的歌名、曲风和封面图片。",
        "Mixed": "多个值",
        "Leave a field blank to keep each song’s existing value.": "留空某个字段将保留每首歌曲原有的信息。",
        "Apply": "应用",
        "Updated tags for %@": "已更新 %@ 的标签",
        "Batch Tag Editing": "批量编辑标签",

        // Pinned Queue Management & Undo
        "Switch Queue": "切换队列",
        "Manage Queues": "管理队列",
        "Deleted “%@”": "已删除“%@”",
        "Queue Actions": "队列操作",
        "Swipe left on a queue to delete": "向左轻扫队列即可删除",
        
        // Artist Splitting
        "Artist Splitting": "艺人拆分",
        "Split Multiple Artists": "拆分多位艺人",
        "Artist Separators": "拆分符号",
        "Protected Artists": "不拆分的艺人",
        "Separate multiple entries with commas. Leave empty or turn off to keep the full artist name.": "多个项目请用逗号分隔；留空或关闭则按完整艺人名显示。",
        "Reset to Default Separators": "恢复默认设置",
    ]
}
