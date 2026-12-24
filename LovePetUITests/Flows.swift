import XCTest

final class Flows: XCTestCase {
  func testCompanionStaysSeparateFromCareAndFoldsAway() {
    continueAfterFailure = false
    let app = launchFresh()
    let expand = app.buttons["bafang.expand"]
    let cat = app.buttons["bafang.cat"]
    XCTAssertTrue(app.buttons["添加第一只宠物"].waitForExistence(timeout: 15))
    if expand.exists { expand.tap() }
    XCTAssertTrue(cat.waitForExistence(timeout: 5))
    cat.tap()
    XCTAssertTrue(app.buttons["添加第一只宠物"].exists)
    addPet("Pip", in: app)
    XCTAssertTrue(app.buttons["today.photo"].waitForExistence(timeout: 8))
    app.buttons["bafang.04-spin"].tap()
    XCTAssertEqual(cat.value as? String, "转圈")
    app.buttons["bafang.02-left-paw"].tap()
    XCTAssertEqual(cat.value as? String, "握左手")
    app.buttons["bafang.collapse"].tap()
    XCTAssertTrue(expand.waitForExistence(timeout: 5))
    app.terminate()
    app.launch()
    XCTAssertTrue(expand.waitForExistence(timeout: 10))
    expand.tap()
    app.buttons["today.recent"].tap()
    XCTAssertTrue(app.staticTexts["这天还没有记录"].waitForExistence(timeout: 5))
    attachScreenshot("互动不会新增照护记录")
  }

  func testPhotoRequiresChoosingAPetBeforeCameraInAllPetsMode() {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Mochi", in: app)
    app.buttons["宠物"].tap()
    app.buttons["添加宠物"].tap()
    fillPet("Pip", in: app)
    app.buttons["今日"].tap()
    app.buttons["today.photo"].tap()
    XCTAssertTrue(app.buttons["entry.pet"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["保存"].isEnabled)
    app.buttons["取消"].tap()
    app.buttons["today.recent"].tap()
    XCTAssertTrue(app.staticTexts["这天还没有记录"].waitForExistence(timeout: 5))
  }

  func testRoutineIntervalsStayWithTheirPets() {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Mochi", in: app)
    app.buttons["宠物"].tap()
    app.buttons["添加宠物"].tap()
    fillPet("Pip", in: app)
    app.buttons["今日"].tap()
    app.buttons["记照护"].tap()
    app.buttons["剪指甲"].tap()
    selectPet("Mochi", in: app)
    let field = app.textFields["entry.repeatDays"]
    field.tap()
    field.typeText("14")
    selectPet("Pip", in: app)
    XCTAssertNotEqual(field.value as? String, "14")
    field.tap()
    field.typeText("28")
    selectPet("Mochi", in: app)
    XCTAssertEqual(field.value as? String, "14")
    app.buttons["保存"].tap()
    XCTAssertTrue(app.buttons["查看记录"].waitForExistence(timeout: 8))
    app.buttons["关闭保存提示"].tap()
    app.buttons["记照护"].tap()
    app.buttons["剪指甲"].tap()
    selectPet("Mochi", in: app)
    XCTAssertEqual(field.value as? String, "14")
  }

  func testTodayWaterAndCareRoutinePersist() {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Mochi", in: app)

    let water = app.buttons["today.logWater"]
    XCTAssertTrue(water.waitForExistence(timeout: 8))
    if !water.isHittable { app.swipeUp() }
    water.tap()
    let amount = app.textFields["entry.quantity"]
    XCTAssertTrue(amount.waitForExistence(timeout: 5))
    amount.tap()
    amount.typeText("25")
    app.buttons["保存"].tap()
    XCTAssertTrue(message("饮水 25 毫升", in: app).waitForExistence(timeout: 8))
    app.buttons["关闭保存提示"].tap()
    attachScreenshot("今日饮食三种记录来源")

    let care = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mochi的护理")).firstMatch
    if !care.isHittable { app.swipeUp() }
    XCTAssertTrue(care.waitForExistence(timeout: 5))
    care.tap()
    let nails = app.buttons["记录剪指甲"]
    XCTAssertTrue(nails.waitForExistence(timeout: 5))
    nails.tap()
    let interval = app.textFields["entry.repeatDays"]
    XCTAssertTrue(interval.waitForExistence(timeout: 5))
    interval.tap()
    interval.typeText("14")
    app.buttons["保存"].tap()
    XCTAssertTrue(message("剪指甲", in: app).waitForExistence(timeout: 8))
    app.terminate()
    app.launch()
    XCTAssertTrue(water.waitForExistence(timeout: 8))
    if !care.isHittable { app.swipeUp() }
    care.tap()
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", "到期")).firstMatch.waitForExistence(timeout: 5))
    attachScreenshot("真正在模拟器保存的周期护理")
    nails.tap()
    XCTAssertTrue(interval.waitForExistence(timeout: 5))
    XCTAssertEqual(interval.value as? String, "14")
  }

  func testFirstPetAndRelaunch() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["LOVEPET_TEST_LIBRARY"] = UUID().uuidString
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    XCTAssertTrue(app.buttons["添加第一只宠物"].waitForExistence(timeout: 20))
    app.buttons["添加第一只宠物"].tap()
    let name = app.textFields["pet.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    name.tap()
    name.typeText("Mimi")
    app.buttons["保存"].tap()
    XCTAssertTrue(app.buttons["Mimi的档案"].waitForExistence(timeout: 8))
    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["Mimi的档案"].waitForExistence(timeout: 10))
    app.buttons["Mimi的档案"].tap()
    XCTAssertTrue(app.staticTexts["Mimi"].waitForExistence(timeout: 5))
    app.buttons["健康"].tap()
    XCTAssertTrue(app.navigationBars["健康簿"].waitForExistence(timeout: 5))
    app.buttons["疫苗接种教程"].tap()
    XCTAssertTrue(app.navigationBars["初免看周龄"].waitForExistence(timeout: 5))
  }
  func testMealPlanAndActualPortion() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["LOVEPET_TEST_LIBRARY"] = UUID().uuidString
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    app.buttons["添加第一只宠物"].tap()
    app.textFields["pet.name"].tap()
    app.textFields["pet.name"].typeText("Nana")
    app.buttons["保存"].tap()
    app.buttons["添加照护计划"].tap()
    app.textFields["plan.title"].tap()
    app.textFields["plan.title"].typeText("Dinner")
    app.textFields["plan.amount"].tap()
    app.textFields["plan.amount"].typeText("40")
    app.buttons["保存"].tap()
    let meal = app.buttons["记录这顿餐　→"]
    XCTAssertTrue(meal.waitForExistence(timeout: 8))
    meal.tap()
    XCTAssertEqual(app.textFields["task.amount"].value as? String, "40")
    app.buttons["task.minus"].tap()
    XCTAssertEqual(app.textFields["task.amount"].value as? String, "35")
    app.buttons["保存到Nana的档案"].tap()
    XCTAssertTrue(app.buttons["查看记录"].waitForExistence(timeout: 8))
    app.buttons["查看记录"].tap()
    XCTAssertTrue(app.staticTexts["35 克"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["计划原定"].exists)
    app.buttons["修正记录"].tap()
    replaceAmount(in: app, with: "30")
    app.buttons["保存"].tap()
    XCTAssertTrue(app.staticTexts["30 克"].waitForExistence(timeout: 8))
    app.terminate()
    app.launch()
    app.buttons["Nana的档案"].tap()
    XCTAssertTrue(app.staticTexts["30 克"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.staticTexts.matching(identifier: "Dinner").count, 1)
    XCTAssertFalse(app.staticTexts["35 克"].exists)
    app.staticTexts["Dinner"].tap()
    XCTAssertTrue(app.staticTexts["计划原定"].waitForExistence(timeout: 5))
  }

  func testChoosePetSaveCorrectAndRelaunch() throws {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Mochi", in: app)
    app.buttons["宠物"].tap()
    app.buttons["添加宠物"].tap()
    fillPet("Pip", in: app)
    app.buttons["今日"].tap()

    XCTAssertTrue(app.buttons["记一餐"].waitForExistence(timeout: 8))
    attachScreenshot("双宠今日首屏")
    app.buttons["记一餐"].tap()
    let save = app.buttons["保存"]
    XCTAssertTrue(save.waitForExistence(timeout: 8))
    XCTAssertFalse(save.isEnabled)
    selectPet("Pip", in: app)
    save.tap()
    XCTAssertTrue(app.staticTexts["entry.issue"].waitForExistence(timeout: 5))
    let quantity = app.textFields["entry.quantity"]
    quantity.tap()
    quantity.typeText("35")
    save.tap()
    XCTAssertTrue(app.buttons["查看记录"].waitForExistence(timeout: 8))
    XCTAssertTrue(message("Pip的档案 · 喂食 35 克", in: app).exists)
    attachScreenshot("记录保存结果")
    app.buttons["查看记录"].tap()
    app.buttons["修正记录"].tap()
    replaceAmount(in: app, with: "30")
    save.tap()
    XCTAssertTrue(app.staticTexts["30 克"].waitForExistence(timeout: 8))
    app.buttons["关闭"].tap()
    XCTAssertTrue(message("已更新Pip的档案", in: app).waitForExistence(timeout: 5))

    app.buttons["记照护"].tap()
    app.buttons["遛狗"].tap()
    selectPet("Pip", in: app)
    save.tap()
    XCTAssertTrue(message("Pip的档案 · 遛狗", in: app).waitForExistence(timeout: 8))

    app.terminate()
    app.launch()
    let pip = app.buttons["Pip的档案"]
    XCTAssertTrue(pip.waitForExistence(timeout: 8))
    pip.tap()
    XCTAssertTrue(app.staticTexts["30 克"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.staticTexts.matching(identifier: "喂食").count, 1)
    XCTAssertEqual(app.staticTexts.matching(identifier: "遛狗").count, 1)
    XCTAssertFalse(app.staticTexts["35 克"].exists)
    app.navigationBars.buttons.firstMatch.tap()
    app.buttons["Mochi的档案"].tap()
    XCTAssertTrue(app.staticTexts["还没有记录"].waitForExistence(timeout: 8))
  }

  func testDiaryEmptyValidationAndTextRelaunch() throws {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Kiwi", in: app)
    openDiary(for: "Kiwi", in: app)
    let first = app.buttons["写第一篇日记"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    first.tap()
    app.buttons["保存"].tap()
    XCTAssertTrue(app.staticTexts["entry.issue"].waitForExistence(timeout: 5))
    let title = app.textFields["entry.title"]
    title.tap()
    title.typeText("First day")
    app.buttons["保存"].tap()
    XCTAssertTrue(app.buttons["查看记录"].waitForExistence(timeout: 8))
    app.buttons["查看记录"].tap()
    app.buttons["修正记录"].tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    title.tap()
    title.typeText(" updated")
    app.buttons["保存"].tap()
    XCTAssertTrue(app.staticTexts["First day updated"].waitForExistence(timeout: 5))
    app.terminate()
    app.launch()
    openDiary(for: "Kiwi", in: app)
    XCTAssertTrue(app.staticTexts["First day updated"].waitForExistence(timeout: 8))
  }

  func testMedicationPlanAndManualCheckInWithNotificationsOff() throws {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Taro", in: app)
    disableAppNotifications(in: app)
    app.buttons["健康"].tap()
    app.buttons["用药计划与库存"].tap()
    XCTAssertTrue(app.staticTexts["还没有用药计划"].waitForExistence(timeout: 5))
    app.buttons["添加计划"].tap()
    let title = app.textFields["plan.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    title.tap()
    title.typeText("Fixture")
    let dose = app.textFields["医嘱剂量与单位"]
    dose.tap()
    dose.typeText("Test dose")
    app.buttons["保存"].tap()
    let status = app.staticTexts["爱宠记的照护通知已关闭，仍可在「今日」确认给药。"]
    if !status.waitForExistence(timeout: 8) {
      attachScreenshot("用药计划状态")
      XCTFail(app.debugDescription)
    }
    app.buttons["今日"].tap()
    let next = app.buttons["处理这项安排　→"]
    XCTAssertTrue(next.waitForExistence(timeout: 8))
    next.tap()
    app.buttons["确认已喂药"].tap()
    XCTAssertTrue(message("Taro的档案 · Fixture", in: app).waitForExistence(timeout: 8))
  }

  func testMedicationDuplicateUndoAndRestartAcrossPets() throws {
    continueAfterFailure = false
    let app = launchFresh()
    addPet("Taro", in: app)
    app.buttons["宠物"].tap()
    app.buttons["添加宠物"].tap()
    fillPet("Nori", in: app)
    disableAppNotifications(in: app)
    app.buttons["健康"].tap()

    app.buttons["添加健康记录"].tap()
    app.buttons["用药"].tap()
    selectPet("Nori", in: app)
    fill("Nori baseline", in: app.textFields["entry.title"])
    app.buttons["保存"].tap()
    XCTAssertTrue(message("Nori的档案 · Nori baseline", in: app).waitForExistence(timeout: 8))
    app.buttons["关闭保存提示"].tap()

    openMedicationPlans(in: app)
    addOneDose(in: app, for: "Taro", title: "Taro fixture")
    XCTAssertTrue(app.staticTexts["库存 5"].waitForExistence(timeout: 8))
    let confirm = app.buttons["确认已喂药"]
    app.buttons["今日"].tap()
    app.buttons["处理这项安排　→"].tap()
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.doubleTap()
    XCTAssertTrue(message("Taro的档案 · Taro fixture", in: app).waitForExistence(timeout: 8))

    openCompletedMedication(in: app, title: "Taro fixture")
    XCTAssertFalse(confirm.exists)
    attachScreenshot("同一剂已确认")
    app.buttons["关闭"].tap()
    openMedicationPlans(in: app)
    XCTAssertTrue(app.staticTexts["库存 4"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["库存 3"].exists)
    attachScreenshot("库存只扣一次")
    app.buttons["关闭保存提示"].tap()
    openPetProfile("Taro", in: app)
    XCTAssertEqual(app.staticTexts.matching(identifier: "Taro fixture").count, 1)
    app.navigationBars.buttons.firstMatch.tap()
    openPetProfile("Nori", in: app)
    assertBaselineRecord(in: app)
    XCTAssertFalse(app.staticTexts["Taro fixture"].exists)
    app.navigationBars["宠物档案"].buttons.firstMatch.tap()

    app.buttons["今日"].tap()
    openCompletedMedication(in: app, title: "Taro fixture")
    let undo = app.buttons["撤销这次给药"]
    undo.tap()
    let dialog = app.alerts["撤销这次给药？"]
    XCTAssertTrue(dialog.waitForExistence(timeout: 5))
    dialog.buttons["取消"].tap()
    XCTAssertTrue(app.staticTexts["本次已确认给药"].exists)
    undo.tap()
    dialog.buttons["确认撤销"].tap()
    XCTAssertTrue(app.staticTexts.containing(
      NSPredicate(format: "label CONTAINS %@", "库存已恢复至 5")).firstMatch.waitForExistence(timeout: 5))
    attachScreenshot("撤销后库存已回补")

    app.terminate()
    app.launch()
    openMedicationPlans(in: app)
    XCTAssertTrue(app.staticTexts["库存 5"].waitForExistence(timeout: 8))
    openPetProfile("Taro", in: app)
    XCTAssertTrue(app.staticTexts["还没有记录"].waitForExistence(timeout: 5))
    app.navigationBars.buttons.firstMatch.tap()
    openPetProfile("Nori", in: app)
    assertBaselineRecord(in: app)
    app.navigationBars["宠物档案"].buttons.firstMatch.tap()
    app.buttons["今日"].tap()
    app.buttons["处理这项安排　→"].tap()
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.tap()
    XCTAssertTrue(message("Taro的档案 · Taro fixture", in: app).waitForExistence(timeout: 8))
    openMedicationPlans(in: app)
    XCTAssertTrue(app.staticTexts["库存 4"].waitForExistence(timeout: 8))
  }

  func testMedicationWithSystemNotificationsDenied() throws {
    #if targetEnvironment(simulator)
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["LOVEPET_SYSTEM_SETTINGS_ACCEPTANCE"] == "1",
      "Enable only on the dedicated LovePet simulator.")
    #else
    throw XCTSkip("The iOS Settings check is simulator-only.")
    #endif

    continueAfterFailure = false
    let app = launchFresh()
    addPet("Kumo", in: app)
    app.buttons["我的"].tap()
    let denied = app.staticTexts["系统通知已关闭，可在 iPhone 设置中开启。"]
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    if !denied.waitForExistence(timeout: 3) {
      settings.launch()
      let search = settings.searchFields.firstMatch
      let appResult = settings.staticTexts["爱宠记"].firstMatch
      if !settings.navigationBars["App"].exists {
        let apps = settings.staticTexts["App"].firstMatch
        for _ in 0..<5 where !apps.exists { settings.swipeUp() }
        try XCTSkipUnless(apps.waitForExistence(timeout: 5), "The iOS Apps list was unavailable.")
        apps.tap()
      }
      try XCTSkipUnless(search.waitForExistence(timeout: 5), "The iOS Apps search was unavailable.")
      if search.value as? String != "爱宠记" {
        search.tap()
        search.typeText("爱宠记")
      }
      try XCTSkipUnless(appResult.waitForExistence(timeout: 6), "The iOS Apps search did not return LovePet.")
      appResult.tap()
      let notificationRow = settings.staticTexts["通知"].firstMatch
      try XCTSkipUnless(notificationRow.waitForExistence(timeout: 6), "LovePet's iOS notification settings were unavailable.")
      notificationRow.tap()
      let allow = settings.switches["允许通知"].firstMatch
      try XCTSkipUnless(allow.waitForExistence(timeout: 6), "The iOS authorization switch was unavailable.")
      if allow.value as? String == "1" {
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
      }
      XCTAssertEqual(allow.value as? String, "0")
      attachScreenshot("iOS 已关闭爱宠记通知")
      app.activate()
      app.buttons["检查或开启系统通知"].tap()
    }
    XCTAssertTrue(denied.waitForExistence(timeout: 6))
    XCTAssertEqual(app.switches["照护通知"].value as? String, "1")
    attachScreenshot("爱宠记已读取系统通知拒绝")

    openMedicationPlans(in: app)
    addOneDose(in: app, for: nil, title: "Denied fixture")
    XCTAssertTrue(app.staticTexts["库存 5"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["系统通知已关闭，仍可在「今日」确认给药。"].exists)
    attachScreenshot("系统拒绝后仍可保存计划")
    app.buttons["今日"].tap()
    app.buttons["处理这项安排　→"].tap()
    app.buttons["确认已喂药"].tap()
    XCTAssertTrue(message("Kumo的档案 · Denied fixture", in: app).waitForExistence(timeout: 8))
    attachScreenshot("系统拒绝后仍可手工确认")
    app.terminate()
    app.launch()
    openMedicationPlans(in: app)
    XCTAssertTrue(app.staticTexts["库存 4"].waitForExistence(timeout: 8))
    openPetProfile("Kumo", in: app)
    let record = app.staticTexts.matching(identifier: "Denied fixture")
    XCTAssertTrue(record.firstMatch.waitForExistence(timeout: 6))
    XCTAssertEqual(record.count, 1)
  }

  private func disableAppNotifications(in app: XCUIApplication) {
    app.buttons["我的"].tap()
    let notifications = app.switches["照护通知"]
    XCTAssertTrue(notifications.waitForExistence(timeout: 8))
    if notifications.value as? String == "1" {
      notifications.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }
    XCTAssertEqual(notifications.value as? String, "0")
  }

  private func openMedicationPlans(in app: XCUIApplication) {
    app.buttons["健康"].tap()
    let entry = app.buttons["用药计划与库存"]
    if !app.navigationBars["用药计划"].exists {
      XCTAssertTrue(entry.waitForExistence(timeout: 8))
      entry.tap()
    }
    XCTAssertTrue(app.navigationBars["用药计划"].waitForExistence(timeout: 8))
  }

  private func addOneDose(in app: XCUIApplication, for pet: String?, title: String) {
    app.buttons["添加计划"].tap()
    if let pet {
      let picker = app.buttons["plan.pet"]
      XCTAssertTrue(picker.waitForExistence(timeout: 5))
      picker.tap()
      app.buttons[pet].tap()
    }
    fill(title, in: app.textFields["plan.title"])
    fill("Test dose", in: app.textFields["医嘱剂量与单位"])
    fill("5", in: app.textFields["plan.stock"])
    fill("1", in: app.textFields["plan.cost"])
    app.buttons["plan.repeat"].tap()
    app.buttons["仅一次"].tap()
    app.buttons["保存"].tap()
  }

  private func fill(_ value: String, in field: XCUIElement) {
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText(value)
  }

  private func openPetProfile(_ pet: String, in app: XCUIApplication) {
    app.buttons["宠物"].tap()
    XCTAssertTrue(app.navigationBars["我的宠物"].waitForExistence(timeout: 8))
    let profile = app.buttons.containing(.staticText, identifier: pet).firstMatch
    XCTAssertTrue(profile.waitForExistence(timeout: 8))
    profile.tap()
    XCTAssertTrue(app.navigationBars["宠物档案"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts[pet].waitForExistence(timeout: 8))
  }

  private func assertBaselineRecord(in app: XCUIApplication) {
    let record = app.staticTexts.matching(identifier: "Nori baseline")
    if !record.firstMatch.waitForExistence(timeout: 6) {
      attachScreenshot("另一只宠物的照护时间线")
      XCTFail(app.debugDescription)
    }
    XCTAssertEqual(record.count, 1)
  }

  private func openCompletedMedication(in app: XCUIApplication, title: String) {
    let row = app.buttons.containing(.staticText, identifier: title).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 8))
    row.tap()
    XCTAssertTrue(app.staticTexts["本次已确认给药"].waitForExistence(timeout: 5))
  }

  private func launchFresh() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["LOVEPET_TEST_LIBRARY"] = UUID().uuidString
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    return app
  }

  private func addPet(_ name: String, in app: XCUIApplication) {
    let add = app.buttons["添加第一只宠物"]
    XCTAssertTrue(add.waitForExistence(timeout: 15))
    add.tap()
    fillPet(name, in: app)
  }

  private func fillPet(_ name: String, in app: XCUIApplication) {
    let field = app.textFields["pet.name"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText(name)
    app.buttons["保存"].tap()
  }

  private func selectPet(_ name: String, in app: XCUIApplication) {
    let picker = app.buttons["entry.pet"]
    XCTAssertTrue(picker.waitForExistence(timeout: 5))
    picker.tap()
    app.buttons[name].tap()
  }

  private func replaceAmount(in app: XCUIApplication, with amount: String) {
    let field = app.textFields["entry.quantity"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    guard let previous = field.value as? String else {
      XCTFail("Expected a prefilled quantity")
      return
    }
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + amount)
  }

  private func openDiary(for name: String, in app: XCUIApplication) {
    let profile = app.buttons["\(name)的档案"]
    XCTAssertTrue(profile.waitForExistence(timeout: 8))
    profile.tap()
    app.buttons["成长日记"].tap()
  }

  private func message(_ text: String, in app: XCUIApplication) -> XCUIElement {
    app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  private func attachScreenshot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
