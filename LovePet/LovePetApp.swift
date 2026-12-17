import SwiftUI
import UserNotifications

@main @MainActor
struct LovePetApp: App {
  @State private var store: CareStore
  @State private var sync = FeedSync()
  @State private var actions: NotificationActions

  init() {
    var folder = URL.applicationSupportDirectory.appendingPathComponent(
      "LovePet", isDirectory: true)
    #if DEBUG
      if let key = ProcessInfo.processInfo.environment["LOVEPET_TEST_LIBRARY"],
        let id = UUID(uuidString: key)
      {
        folder = URL.temporaryDirectory.appendingPathComponent(id.uuidString)
      }
    #endif
    _store = State(initialValue: CareStore(directory: folder))
    let handler = NotificationActions()
    _actions = State(initialValue: handler)
    UNUserNotificationCenter.current().delegate = handler
    ReminderService.shared.register()
  }
  var body: some Scene {
    WindowGroup { RootView().environment(store).environment(sync).environment(actions) }
      .backgroundTask(.appRefresh("app.lovepet.care.refresh")) {
        await RootView.scheduleRefresh()
        let bindings = await store.library.feeders
        for binding in bindings {
          if Task.isCancelled { break }
          await sync.refresh(binding, store: store)
        }
        await ReminderService.shared.sync(store.library)
      }
  }
}
