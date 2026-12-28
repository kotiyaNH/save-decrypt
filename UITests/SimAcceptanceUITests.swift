// SimAcceptanceUITests.swift —— 存档解密 iOS 模拟器验收（simrig 落地版）
//
// 云端 Mac 模拟器上跑（.github/workflows/ios-simulator-acceptance.yml 手动触发），
// 截图进 artifact。拦：点开闪退、入口死按钮（不可点/点了没反应）、
// 深浅模式、安全区/布局（每屏截图）。真机项（签名安装/玻璃折射/震动）不在此列。
//
// App 侧标识：homeRoot 首屏标志（解密页衬线大标题）、
// tabDecrypt/tabHistory/tabSettings 三入口（手机系统 TabView 的
// tabItem 标签、iPad 侧栏行）、statusBar 状态汇总行。
// 旧窗口外壳已全拆，其窗口按钮与恢复入口标识随之删除，
// 本测试不再断言它们。
// 开屏引导首次一遍：验收运行传 SIM_ACCEPTANCE=1，App 跳过引导
// 直达首屏（不写已看标记）；若引导仍出现，测试点「跳过」兜底。
// 深浅模式走 workflow 的 simctl ui appearance（App 用语义色跟随系统）。
// iPhone 锁竖屏：横屏测试转不过去时明说未验，不假装测过。

import XCTest

final class SimAcceptanceUITests: XCTestCase {

    /// 首屏标志元素 identifier：它出现 = App 没闪退且首屏渲染出来了
    private let homeIdentifier = "homeRoot"

    /// 主要入口 identifier 与标签，按用户实际使用顺序排
    private let entries: [(identifier: String, label: String)] = [
        ("tabDecrypt", "解密"),
        ("tabHistory", "记录"),
        ("tabSettings", "设置"),
    ]

    /// 单个元素最长等待秒数。模拟器冷启动慢，给足；超时即判失败。
    private let elementTimeout: TimeInterval = 25

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        if let appearance = ProcessInfo.processInfo.environment["SIM_APPEARANCE"] {
            app.launchEnvironment["SIM_APPEARANCE"] = appearance
        }
        // 告诉 App 这是验收运行：跳过首启引导直达首屏
        app.launchEnvironment["SIM_ACCEPTANCE"] = "1"
        app.launch()
        dismissOnboardingIfNeeded()
    }

    /// 引导兜底：SIM_ACCEPTANCE 未生效时点「跳过」进首屏，
    /// 不让验收卡在引导页假报首屏缺失。
    private func dismissOnboardingIfNeeded() {
        let skip = app.buttons["onboardingSkip"]
        if skip.waitForExistence(timeout: 3), skip.isHittable {
            skip.tap()
        }
    }

    /// 入口元素：优先 identifier（iPad 侧栏行），
    /// 手机系统 TabView 找不到时回退 tabBars 按标签找。
    private func entryElement(identifier: String, label: String) -> XCUIElement {
        let byIdentifier = app.descendants(matching: .any)[identifier]
        if byIdentifier.exists, byIdentifier.isHittable {
            return byIdentifier
        }
        let tabButton = app.tabBars.buttons[label]
        if tabButton.exists {
            return tabButton
        }
        return byIdentifier
    }

    // MARK: - 第一关：点开不闪退、首屏真出来

    func testLaunchShowsHome() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(
            home.waitForExistence(timeout: elementTimeout),
            "首屏标志元素 \(homeIdentifier) \(Int(elementTimeout)) 秒内没出现："
                + "要么启动闪退，要么卡在引导/加载。先看 artifact 里的崩溃日志和启动截图。")
        screenshot(named: "01-home")
    }

    // MARK: - 第一关半：横屏空间

    func testLandscapeLayout() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来，横屏无意义")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        _ = app.wait(for: .runningForeground, timeout: 2)
        Thread.sleep(forTimeInterval: 0.8)
        screenshot(named: "01b-home-landscape")
        if app.frame.width <= app.frame.height {
            // App 锁竖屏时转不过去：明说横屏未验，不假装测过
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
        XCTAssertFalse(entries.isEmpty, "entries 是空的：没填入口等于没测")
        XCTAssertEqual(
            Set(entries.map(\.identifier)).count, entries.count,
            "entries 有重复 identifier：重复入口会重复点、漏掉真入口")
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来，遍历无意义")

        for (index, entry) in entries.enumerated() {
            let element = entryElement(
                identifier: entry.identifier, label: entry.label)
            XCTAssertTrue(
                element.waitForExistence(timeout: elementTimeout),
                "入口 \(entry.identifier)（\(entry.label)）不存在：identifier 没加，或入口被改版弄丢了")
            // 死按钮检测核心：存在 ≠ 能点。被覆盖层/底栏盖住时
            // isHittable 为 false，正是「按钮都在就是点不动」的机器可查版。
            XCTAssertTrue(
                element.isHittable,
                "入口 \(entry.identifier) 存在但不可点（isHittable=false）："
                    + "多半被覆盖层/手势层/安全区外区域挡住，看截图确认")
            let beforeShot = index > 0 ? app.screenshot().pngRepresentation : Data()
            element.tap()
            _ = app.wait(for: .runningForeground, timeout: 2)
            Thread.sleep(forTimeInterval: 0.8)
            // 能点但点了没反应同样算死按钮：入口（除当前页）点完画面必须变
            if index > 0 {
                XCTAssertNotEqual(
                    beforeShot, app.screenshot().pngRepresentation,
                    "入口 \(entry.identifier) 点完画面没变：按钮能点但没反应")
            }
            screenshot(named: String(format: "%02d-entry-%@", index + 2, entry.identifier))
            returnHome(after: entry.identifier)
        }
    }

    // MARK: - 第三关：外壳入口都得能点

    func testVisibleButtonsAreHittable() {
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: elementTimeout), "首屏没起来")

        // 只查外壳三入口：TabView 保活会让其它页按钮也留在
        // 无障碍树里且被当前页盖住，全量扫会误判死按钮。
        var dead: [String] = []
        var smallTargets: [String] = []
        for entry in entries {
            let element = entryElement(
                identifier: entry.identifier, label: entry.label)
            XCTAssertTrue(
                element.waitForExistence(timeout: elementTimeout),
                "外壳入口 \(entry.identifier) 缺失")
            guard element.isEnabled else { continue }
            let frame = element.frame
            let visible = frame.intersection(app.frame)
            guard !visible.isNull,
                  visible.width * visible.height >= frame.width * frame.height * 0.5
            else { continue }
            guard frame.width > 1, frame.height > 1 else { continue }
            if frame.width < 44 || frame.height < 44 {
                smallTargets.append(
                    "\(entry.identifier) \(Int(frame.width))x\(Int(frame.height))pt")
            }
            if !element.isHittable {
                dead.append(entry.identifier)
            }
        }
        XCTAssertTrue(
            dead.isEmpty,
            "首屏有 \(dead.count) 个可见但不可点的入口：\(dead.joined(separator: ", "))。"
                + "查覆盖层触摸吞没/底栏整层挡顶部那类老问题。")
        if !smallTargets.isEmpty {
            let note = XCTAttachment(string: "小于 44pt 的可见入口（只记录不判死，人工核对命中区）:\n"
                + smallTargets.joined(separator: "\n"))
            note.name = "small-touch-targets"
            note.lifetime = .keepAlways
            add(note)
        }
        screenshot(named: "90-home-buttons-checked")
    }

    // MARK: - 工具

    /// 回解密页并断言真回去了，不断言状态漂移会拖到后面才报。
    private func returnHome(after identifier: String) {
        if identifier != "tabDecrypt" {
            let homeTab = entryElement(identifier: "tabDecrypt", label: "解密")
            XCTAssertTrue(homeTab.waitForExistence(timeout: 5),
                          "回程入口 tabDecrypt 不存在")
            XCTAssertTrue(homeTab.isHittable, "回程入口 tabDecrypt 不可点")
            homeTab.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        let home = app.descendants(matching: .any)[homeIdentifier]
        XCTAssertTrue(home.waitForExistence(timeout: 5),
                      "点完入口 \(identifier) 后首屏标志 \(homeIdentifier) 不出现：子页卡住")
    }

    private func screenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
