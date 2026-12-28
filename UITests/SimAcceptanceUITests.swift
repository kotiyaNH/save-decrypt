// SimAcceptanceUITests.swift —— 存档解密 iOS 模拟器验收（simrig 落地版）
//
// 云端 Mac 模拟器上跑（.github/workflows/ios-simulator-acceptance.yml 手动触发），
// 截图进 artifact。拦：点开闪退、入口死按钮（不可点/点了没反应）、
// 深浅模式、安全区/布局（每屏截图）。真机项（签名安装/玻璃折射/震动）不在此列。
//
// App 侧标识（ContentView）：homeRoot 首屏标志、tabDecrypt/tabHistory/tabSettings
// 胶囊菜单三入口、windowCollapse/windowReset/windowClose 窗口按钮、statusBar。
// 开屏约 2.2 秒且期间主页 accessibilityHidden，首屏断言等它消失后才成立。
// 深浅模式走 workflow 的 simctl ui appearance（App 用语义色跟随系统），
// 不需要 App 侧 DEBUG 开关；SIM_APPEARANCE 仅作记录传给 App，App 可忽略。
// iPhone 锁竖屏：横屏测试转不过去时明说未验，不假装测过。

import XCTest

final class SimAcceptanceUITests: XCTestCase {

    // MARK: - 占位符（改这里）

    /// 首屏标志元素 identifier：它出现 = App 没闪退且首屏渲染出来了
    private let homeIdentifier = "homeRoot"

    /// 主要入口 identifier，按用户实际使用顺序排
    private let entryIdentifiers = [
        "tabDecrypt",
        "tabHistory",
        "tabSettings",
    ]

    /// 单个元素最长等待秒数。模拟器冷启动慢，给足；超时即判失败，不无限等。
    private let elementTimeout: TimeInterval = 25  // 含开屏约 2.2 秒 + 模拟器冷启动

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false  // 首屏都起不来，后面不用测了，直接报
        app = XCUIApplication()
        // 深浅模式约定：workflow 用 SIM_APPEARANCE 环境变量传进来
        if let appearance = ProcessInfo.processInfo.environment["SIM_APPEARANCE"] {
            app.launchEnvironment["SIM_APPEARANCE"] = appearance
        }
        // 告诉 App 这是验收运行：可用来关动画/跳过首启引导/灌测试数据（App 侧按需实现）
        app.launchEnvironment["SIM_ACCEPTANCE"] = "1"
        app.launch()
    }

    // MARK: - 第一关：点开不闪退、首屏真出来

    func testLaunchShowsHome() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(
            home.waitForExistence(timeout: elementTimeout),
            "首屏标志元素 \(homeIdentifier) \(Int(elementTimeout)) 秒内没出现："
                + "要么启动闪退，要么卡在开屏/加载。先看 artifact 里的崩溃日志和启动截图。")
        screenshot(named: "01-home")
    }

    // MARK: - 第一关半：横屏空间（固定栏占比/左右安全区最容易翻车）

    func testLandscapeLayout() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来，横屏无意义")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        _ = app.wait(for: .runningForeground, timeout: 2)
        Thread.sleep(forTimeInterval: 0.8)
        screenshot(named: "01b-home-landscape")
        if app.frame.width <= app.frame.height {
            // App 锁竖屏时转不过去：明说横屏未验，不假装测过，也不误判失败
            let note = XCTAttachment(string: "旋转后仍是竖屏（\(Int(app.frame.width))x\(Int(app.frame.height))），App 可能锁竖屏，横屏布局本轮未验")
            note.name = "landscape-not-verified"
            note.lifetime = .keepAlways
            add(note)
            return
        }
        XCTAssertTrue(home.isHittable, "横屏下首屏标志元素不可点：查左右安全区与固定栏遮挡，看横屏截图")
    }

    // MARK: - 第二关：主要入口逐个点，每屏截图

    func testTraverseMainEntries() {
        // 入口列表为空/重复时遍历会空转假绿，先把模板本身查清
        XCTAssertFalse(entryIdentifiers.isEmpty, "entryIdentifiers 是空的：没填入口等于没测，先按占位符清单填")
        XCTAssertEqual(Set(entryIdentifiers).count, entryIdentifiers.count,
                       "entryIdentifiers 有重复：重复入口会重复点、漏掉真入口")
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来，遍历无意义")

        for (index, identifier) in entryIdentifiers.enumerated() {
            let entry = app.descendants(matching: .any)[identifier]
            XCTAssertTrue(
                entry.waitForExistence(timeout: elementTimeout),
                "入口 \(identifier) 不存在：identifier 没加，或入口被改版弄丢了")
            // 死按钮检测核心：存在 ≠ 能点。被透明层/底栏/压暗层盖住时 isHittable 为 false，
            // 这正是历史上「按钮都在就是点不动」的机器可查版本。
            XCTAssertTrue(
                entry.isHittable,
                "入口 \(identifier) 存在但不可点（isHittable=false）："
                    + "多半被覆盖层/手势层/安全区外区域挡住，看截图确认")
            let beforeShot = index > 0 ? app.screenshot().pngRepresentation : Data()
            entry.tap()
            // 等页面切换落稳再截图，避免截到转场中间帧
            _ = app.wait(for: .runningForeground, timeout: 2)
            Thread.sleep(forTimeInterval: 0.8)
            // 死按钮的另一面: 能点但点了没反应。入口(除第一个当前页入口)点完
            // 画面必须变; 像素一模一样就是没导航/没弹层, 别让它假绿。
            // 若某入口本就是同页动作(收藏/开关), 把它移出 entryIdentifiers 单独写测试。
            if index > 0 {
                XCTAssertNotEqual(
                    beforeShot, app.screenshot().pngRepresentation,
                    "入口 \(identifier) 点完画面没变：按钮能点但没反应，或 returnHome 后本就停在该页")
            }
            screenshot(named: String(format: "%02d-entry-%@", index + 2, identifier))
            returnHome(after: identifier)
        }
    }

    // MARK: - 第三关：当前屏所有可见按钮都得能点

    func testVisibleButtonsAreHittable() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来")

        // 只查带 identifier 的外壳按钮（胶囊菜单+窗口按钮）：TabView 保活会让
        // 其它页的按钮也留在无障碍树里且被当前页盖住，全量扫会把它们误判死按钮。
        // 各页内容按钮靠入口遍历+截图覆盖；给内容按钮加 identifier 后可扩到这里。
        let shellIdentifiers = ["tabDecrypt", "tabHistory", "tabSettings",
                                "windowCollapse", "windowReset", "windowClose"]
        let buttons = shellIdentifiers.map { app.buttons[$0] }
        XCTAssertEqual(buttons.filter { $0.exists }.count, shellIdentifiers.count,
                       "外壳按钮 identifier 缺失：\(shellIdentifiers)")
        var dead: [String] = []
        var smallTargets: [String] = []
        for button in buttons where button.exists && button.isEnabled {
            let frame = button.frame
            // 只查大半个身子在屏幕内的：贴边露一截的按钮中心点本就点不到，
            // 算死按钮是误报（滚动区边缘常见）
            let visible = frame.intersection(app.frame)
            guard !visible.isNull,
                  visible.width * visible.height >= frame.width * frame.height * 0.5
            else { continue }
            // 尺寸为零的隐藏占位不算
            guard frame.width > 1, frame.height > 1 else { continue }
            // 触摸目标小于 44pt 只记录不判死：系统按钮常有超出 frame 的命中区，
            // frame 小不等于点不准；但自研小按钮要靠这份名单人工核对截图。
            if frame.width < 44 || frame.height < 44 {
                let name = !button.identifier.isEmpty ? button.identifier
                    : (!button.label.isEmpty ? button.label : "无名按钮@\(button.frame)")
                smallTargets.append("\(name) \(Int(frame.width))x\(Int(frame.height))pt")
            }
            if !button.isHittable {
                let name = !button.identifier.isEmpty ? button.identifier
                    : (!button.label.isEmpty ? button.label : "无名按钮@\(button.frame)")
                dead.append(name)
            }
        }
        XCTAssertTrue(
            dead.isEmpty,
            "首屏有 \(dead.count) 个可见但不可点的按钮：\(dead.joined(separator: ", "))。"
                + "查覆盖层触摸吞没/底栏整层挡顶部那类老问题。")
        if !smallTargets.isEmpty {
            let note = XCTAttachment(string: "小于 44pt 的可见按钮（只记录不判死，人工核对命中区）:\n"
                + smallTargets.joined(separator: "\n"))
            note.name = "small-touch-targets"
            note.lifetime = .keepAlways
            add(note)
        }
        screenshot(named: "90-home-buttons-checked")
    }

    // MARK: - 工具

    /// 回解密页并断言真回去了：胶囊菜单结构，点 tabDecrypt。
    /// 不断言的话状态漂移会拖到后面入口才报，定位不到是哪一步没回去。
    private func returnHome(after identifier: String) {
        if identifier != "tabDecrypt" {
            let homeTab = app.descendants(matching: .any)["tabDecrypt"]
            XCTAssertTrue(homeTab.waitForExistence(timeout: 5),
                          "回程入口 tabDecrypt 不存在")
            XCTAssertTrue(homeTab.isHittable, "回程入口 tabDecrypt 不可点")
            homeTab.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: 5),
                      "点完入口 \(identifier) 后首屏标志 \(homeIdentifier) 不出现：子页卡住或面板被关")
    }

    /// 截图存 XCTAttachment，workflow 用 xcresulttool 导出进 artifact。
    /// lifetime 必须 keepAlways，否则测试通过后附件会被删，等于没截。
    private func screenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
