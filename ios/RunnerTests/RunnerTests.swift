import Flutter
import UIKit
import XCTest
@testable import Runner
@testable import secure_application

class RunnerTests: XCTestCase {

  // 期限切れのブックマークは、アクセス開始済みのURLから作り直して保存し直す。
  func testStaleBookmarkIsRecreatedFromResolvedURL() {
    let url = URL(fileURLWithPath: "/tmp/charmshelf-export-destination", isDirectory: true)
    var requested: [URL] = []
    let outcome = AppDelegate.refreshBookmark(isStale: true, url: url) { target in
      requested.append(target)
      return Data([1, 2, 3])
    }
    XCTAssertEqual(outcome, .refreshed(Data([1, 2, 3]).base64EncodedString()))
    XCTAssertEqual(requested, [url])
  }

  func testFreshBookmarkIsNotRecreated() {
    let url = URL(fileURLWithPath: "/tmp/charmshelf-export-destination", isDirectory: true)
    var called = false
    let outcome = AppDelegate.refreshBookmark(isStale: false, url: url) { _ in
      called = true
      return Data()
    }
    XCTAssertEqual(outcome, .fresh)
    XCTAssertFalse(called)
  }

  // 作り直せない期限切れは、成功と区別して呼び出し側へ伝える。
  func testStaleBookmarkReportsFailureWhenRecreationFails() {
    struct RecreateError: Error {}
    let url = URL(fileURLWithPath: "/tmp/charmshelf-export-destination", isDirectory: true)
    let outcome = AppDelegate.refreshBookmark(isStale: true, url: url) { _ in
      throw RecreateError()
    }
    XCTAssertEqual(outcome, .failed)
  }

  func testPrivacyWindowSelectionPrefersKeyWindow() {
    let fallback = UIWindow()
    let key = TestKeyWindow()
    XCTAssertTrue(PrivacyProtectionController.preferredWindow(in: [fallback, key]) === key)
  }

  func testPrivacyWindowSelectionIgnoresHiddenWindow() {
    let hidden = UIWindow()
    hidden.isHidden = true
    let visible = UIWindow()
    visible.isHidden = false
    XCTAssertTrue(PrivacyProtectionController.preferredWindow(in: [hidden, visible]) === visible)
  }

  // A cover that outlives the inactive state hides the lock screen and swallows
  // the PIN taps.
  func testSecureApplicationCoverLeavesWhenSceneBecomesActive() throws {
    let (plugin, scene, window) = try securedPlugin()

    post(UIScene.willDeactivateNotification, scene)
    XCTAssertTrue(
      waitUntil { window.viewWithTag(SwiftSecureApplicationPlugin.blurViewTag) != nil },
      "The cover should appear when the scene deactivates")

    post(UIScene.didActivateNotification, scene)
    // The cover fades out and is removed in the animation's completion, so wait
    // for that instead of a fixed time a loaded simulator can overrun.
    XCTAssertTrue(
      waitUntil {
        window.viewWithTag(SwiftSecureApplicationPlugin.colorViewTag) == nil
          && window.viewWithTag(SwiftSecureApplicationPlugin.blurViewTag) == nil
      },
      "The cover should leave when the scene becomes active")
    withExtendedLifetime(plugin) {}
  }

  func testSecureApplicationCoverStaysWhenSceneDeactivatesDuringFade() throws {
    let (plugin, scene, window) = try securedPlugin()

    post(UIScene.willDeactivateNotification, scene)
    post(UIScene.didActivateNotification, scene)
    post(UIScene.willDeactivateNotification, scene)
    waitForFade()

    XCTAssertEqual(window.viewWithTag(SwiftSecureApplicationPlugin.colorViewTag)?.alpha, 1)
    XCTAssertEqual(window.viewWithTag(SwiftSecureApplicationPlugin.blurViewTag)?.alpha, 1)

    plugin.handle(FlutterMethodCall(methodName: "open", arguments: nil)) { _ in }
    post(UIScene.didActivateNotification, scene)
  }

  private func securedPlugin() throws -> (SwiftSecureApplicationPlugin, UIWindowScene, UIWindow) {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = try XCTUnwrap(SwiftSecureApplicationPlugin.preferredWindow(in: scene.windows))
    let plugin = SwiftSecureApplicationPlugin()
    plugin.handle(FlutterMethodCall(methodName: "secure", arguments: nil)) { _ in }
    return (plugin, scene, window)
  }

  // The observers run on the main queue, which a post from the main thread
  // reaches before returning.
  private func post(_ name: Notification.Name, _ scene: UIWindowScene) {
    NotificationCenter.default.post(name: name, object: scene)
  }

  // Runs the main run loop, where the fade's completion is delivered, until the
  // condition holds. The generous limit only matters when a test fails: CI
  // simulators have stalled the main thread for tens of seconds.
  private func waitUntil(timeout: TimeInterval = 60, _ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition() && Date() < deadline {
      RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
    }
    return condition()
  }

  // For asserting that nothing happens: the fade is 0.5 s, so a cover that
  // would be removed by it is gone after this.
  private func waitForFade() {
    let faded = expectation(description: "fade finished")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { faded.fulfill() }
    wait(for: [faded], timeout: 5)
  }

}

private final class TestKeyWindow: UIWindow {
  override var isKeyWindow: Bool { true }
}
