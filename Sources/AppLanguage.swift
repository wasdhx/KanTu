import Foundation

// Keep the two versions of each string together. A window can resolve the
// same key again after a language change without rebuilding its image views.
enum AppLanguage: String, CaseIterable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    private static let preferenceKey = "viewerLanguage"

    static func saved(in defaults: UserDefaults) -> Self? {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }

    private func text(_ chinese: String, _ english: String) -> String {
        self == .simplifiedChinese ? chinese : english
    }

    var name: String { text("简体中文", "English") }
    var appName: String { text("看图", "KanTu") }
    var about: String { text("关于看图", "About KanTu") }
    var quit: String { text("退出看图", "Quit KanTu") }
    var ok: String { text("好", "OK") }

    // Menus and toolbar
    var file: String { text("文件", "File") }
    var view: String { text("显示", "View") }
    var edit: String { text("编辑", "Edit") }
    var window: String { text("窗口", "Window") }
    var newWindow: String { text("新建窗口", "New Window") }
    var duplicateWindow: String { text("复制当前窗口", "Duplicate Window") }
    var closeWindow: String { text("关闭窗口", "Close Window") }
    var minimize: String { text("最小化", "Minimize") }
    var bringAllToFront: String { text("将所有窗口移到前面", "Bring All to Front") }
    var openImage: String { text("打开图片", "Open Image") }
    var openFolder: String { text("打开文件夹", "Open Folder") }
    var previous: String { text("上一张", "Previous Image") }
    var next: String { text("下一张", "Next Image") }
    var favorite: String { text("收藏", "Favorite") }
    var favorited: String { text("已收藏", "In Favorites") }
    var toggleFavorite: String { text("收藏或取消收藏", "Toggle Favorite") }
    var favoriteHint: String { text("双击空格收藏，⌘D 切换收藏", "Press Space twice to add to Favorites. Press ⌘D to toggle.") }
    var favorites: String { text("收藏夹", "Favorites") }
    var openFavorites: String { text("打开收藏夹", "Open Favorites") }
    var actualSize: String { text("原始尺寸（100%）", "Actual Size (100%)") }
    var fit: String { text("适应窗口", "Zoom to Fit") }
    var zoomIn: String { text("放大", "Zoom In") }
    var zoomOut: String { text("缩小", "Zoom Out") }
    var thumbnails: String { text("缩略图", "Thumbnails") }
    var toggleThumbnails: String { text("显示或隐藏缩略图", "Show or Hide Thumbnails") }
    var hideThumbnails: String { text("收起预览并沉浸看图", "Hide thumbnails and controls") }
    var showThumbnails: String { text("展开预览，翻页时常驻", "Keep thumbnails visible while browsing") }
    var immersive: String { text("沉浸看图", "Immersive Mode") }
    var spaceKey: String { text("空格键", "Space") }
    var more: String { text("更多操作", "More Actions") }
    var rotateLeft: String { text("向左旋转", "Rotate Left") }
    var rotateRight: String { text("向右旋转", "Rotate Right") }
    var revert: String { text("还原原图", "Revert to Original") }
    var savePNG: String { text("保存 PNG 副本…", "Save PNG Copy…") }
    var saveCopy: String { text("保存副本", "Save Copy") }
    var editedSuffix: String { text("-编辑.png", "-edited.png") }
    var saveFailed: String { text("无法写入图片副本，请使用新的文件名", "Couldn’t save a copy. Try a different filename.") }
    var pauseGIF: String { text("暂停播放 GIF", "Pause GIF") }
    var resumeGIF: String { text("继续播放 GIF", "Resume GIF") }
    var replayGIF: String { text("重新播放 GIF", "Replay GIF") }

    // Window, loading and errors
    var welcome: String { text("打开文件夹或拖入图片，开始浏览", "Open a folder or drag an image here to start browsing.") }
    var loadingList: String { text("正在读取图片列表…", "Loading images…") }
    var loadingImage: String { text("正在打开图片…", "Opening image…") }
    var loadingOriginal: String { text("正在读取原图…", "Loading original…") }
    var originalFailed: String { text("原图读取失败，请重新打开", "Couldn’t load the original. Reopen the image.") }
    var openFailed: String { text("无法打开", "Can’t open") }
    var damagedImage: String { text("图片已损坏或暂时无法打开", "This image is damaged or can’t be opened right now.") }
    var folderFailed: String { text("无法读取图片或文件夹，请检查文件位置和磁盘连接。", "Can’t read this image or folder. Check the file location and drive connection.") }
    var emptyFolder: String { text("这个文件夹中没有支持的图片", "This folder contains no supported images.") }
    var noFavorites: String { text("收藏夹暂无图片", "No Favorites Yet") }
    var favoritesHint: String { text("浏览图片时点击「收藏」或按 ⌘D，就可以在这里找到。", "Click the heart or press ⌘D while viewing an image to add it here.") }
    var emptyFavorites: String { text("收藏夹中没有可用的图片", "No images available in Favorites.") }
    var missingFavorites: String { text("没有可用的收藏图片，请检查原图和磁盘连接。", "Your favorites are unavailable. Check the original files and drive connection.") }
    func unavailable(_ count: Int) -> String {
        text("另有 \(count) 张不可用", count == 1 ? "1 other image unavailable" : "\(count) other images unavailable")
    }

    // Settings
    var settingsMenu: String { text("设置…", "Settings…") }
    var settings: String { text("浏览设置", "Viewing Settings") }
    var languageLabel: String { text("界面语言", "Language") }
    var done: String { text("完成", "Done") }
    var settingsNote: String { text("自动保存，适用于所有看图窗口", "Changes apply to all windows automatically.") }
    var native: String { text("按原始尺寸查看", "Open at Actual Size") }
    var gaps: String { text("照片未铺满时", "If there’s extra space") }
    var blur: String { text("柔化背景", "Blur Background") }
    var fill: String { text("等比铺满", "Zoom to Fill") }
    var nativeFit: String { text("打开和翻页时自动适应窗口，显示整张照片。", "Fit each photo to the window as you browse.") }
    var nativeBlur: String { text("保持 100%，用照片的柔化背景填充留白。", "Keep 100% zoom and blur the background to fill gaps.") }
    var nativeFill: String { text("优先以 100% 显示，留白时放大至铺满窗口。", "Start at 100% and zoom in to fill any gaps.") }
    var followPhoto: String { text("窗口跟随照片比例", "Match Window to Photo") }
    var followOn: String { text("可自由拉伸，翻页时按新照片比例调整。", "Resize the window to match each photo’s proportions.") }
    var followOff: String { text("翻页时保持当前窗口大小。", "Keep the window the same size as you browse.") }
    var reversePan: String { text("反转上下平移方向", "Reverse Vertical Panning") }
    var panOn: String { text("放大后，图片上下移动的方向与系统滚动相反。", "When zoomed in, pan against the scroll direction.") }
    var panOff: String { text("放大后，图片上下移动的方向跟随系统滚动。", "When zoomed in, pan in the scroll direction.") }
    var reversePaging: String { text("反转左右翻页方向", "Reverse Swipe Direction") }
    var pagingOn: String { text("整图时，双指左滑看上一张，右滑看下一张。", "Swipe left to go back or right to go forward.") }
    var pagingOff: String { text("整图时，双指左滑看下一张，右滑看上一张。", "Swipe left to go forward or right to go back.") }

    // Crop
    var crop: String { text("裁切", "Crop") }
    var cropRatio: String { text("裁切比例", "Aspect Ratio") }
    var free: String { text("自由", "Free") }
    var original: String { text("原始", "Original") }
    var cancel: String { text("取消", "Cancel") }
    var reset: String { text("重置", "Reset") }
    var cancelCrop: String { text("取消裁切", "Cancel Crop") }
    var resetCrop: String { text("重置裁切", "Reset Crop") }
    var applyCrop: String { text("应用裁切", "Apply Crop") }
    var applying: String { text("应用中…", "Applying…") }
    var applied: String { text("已应用 ✓", "Applied ✓") }

    // Photo information
    var photoInfo: String { text("照片信息", "Photo Info") }
    var closeInfo: String { text("关闭照片信息", "Close Photo Info") }
    var gestureHelp: String { text("手势提示", "Gestures") }
    var panHint: String { text("双指平移   ·   双击还原", "Pan with two fingers   ·   Double-click to reset") }
    var zoomHint: String { text("双指捏合缩放   ·   左右滑动翻页", "Pinch to zoom   ·   Swipe to browse") }
    var hdrOnSDR: String { text("HDR 图源 / SDR 屏幕", "HDR image / SDR display") }
    var dynamicRange: String { text("动态范围", "Dynamic Range") }
    var hdrHigh: String { text("HDR 高", "High HDR") }
    var hdrMedium: String { text("HDR 适中", "Medium HDR") }
    var openPhoto: String { text("请打开一张照片", "Open a photo") }
    var fileSize: String { text("文件大小", "File size") }
    var reading: String { text("读取中…", "Reading…") }
    var unreadable: String { text("无法读取", "Unavailable") }
    var originalSize: String { text("原始尺寸", "Original size") }
    var currentSize: String { text("当前尺寸", "Current size") }
    var camera: String { text("相机", "Camera") }
    var lens: String { text("镜头", "Lens") }
    var focalLength: String { text("焦距", "Focal length") }
    func equivalent(_ mm: String) -> String { text("等效 \(mm) mm", "\(mm) mm equiv.") }
    var aperture: String { text("光圈", "Aperture") }
    var shutter: String { text("快门", "Shutter") }
    var exposureBias: String { text("曝光补偿", "Exposure comp.") }
    var captureDate: String { text("拍摄时间", "Date taken") }
    var readingMetadata: String { text("正在读取拍摄参数…", "Reading camera data…") }
    var noMetadata: String { text("照片未包含拍摄参数", "No camera data available") }
    func bytes(_ count: Int64) -> String {
        let number = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return text("\(number) 字节", count == 1 ? "1 byte" : "\(number) bytes")
    }

    // Text recognition
    var recognize: String { text("识别图片文字", "Recognize Text") }
    var recognizedText: String { text("识别文字", "Recognized Text") }
    var recognizing: String { text("正在识别…", "Recognizing text…") }
    var closeRecognition: String { text("关闭文字识别", "Close Text Recognition") }
    var results: String { text("识别结果", "Recognized text") }
    var copyAll: String { text("复制全文", "Copy All") }
    var recognitionFailed: String { text("识别失败，请重试", "Couldn’t read text. Try again.") }
    var noText: String { text("未识别到文字", "No text found") }
    var selectOnImage: String { text("可直接在图上选字", "Select text in the photo") }
    var selectToCopy: String { text("可选中文字复制", "Select text to copy") }
    var copied: String { text("已复制 ✓", "Copied ✓") }
    var copyFailed: String { text("复制失败", "Copy failed") }
}
