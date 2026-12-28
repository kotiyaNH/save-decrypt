# 存档解密交接（倒序）

- 2026-12-28：iOS 模拟器验收接入（simrig 落地试跑）。project.yml 加
  SaveDecryptUITests（bundle.ui-testing）+ 显式 scheme；ContentView 加
  无障碍标识（homeRoot/tabDecrypt/tabHistory/tabSettings/窗口按钮/statusBar/
  restorePanel，只加标识不改逻辑）；UITests/SimAcceptanceUITests.swift
  （等开屏→首屏断言→三页逐个点+画面变化断言→外壳死按钮扫描→横屏明说
  未验分支）；.github/workflows/ios-simulator-acceptance.yml 手动触发
  （macos-26、XcodeGen 生成、深浅双轮、崩溃日志 artifact）。
  本地版本号 2.0.1 统一改动未随本次推送，仍在工作区待定。
