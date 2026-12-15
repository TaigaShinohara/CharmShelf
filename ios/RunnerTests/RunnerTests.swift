import Flutter
import UIKit
import XCTest
@testable import Runner
@testable import secure_application

class RunnerTests: XCTestCase {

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
    XCTAssertNotNil(window.viewWithTag(SwiftSecureApplicationPlugin.blurViewTag))

    post(UIScene.didActivateNotification, scene)
    waitForFade()

    XCTAssertNil(window.viewWithTag(SwiftSecureApplicationPlugin.colorViewTag))
    XCTAssertNil(window.viewWithTag(SwiftSecureApplicationPlugin.blurViewTag))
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

  private func waitForFade() {
    let faded = expectation(description: "fade finished")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { faded.fulfill() }
    wait(for: [faded], timeout: 5)
  }

}

private final class TestKeyWindow: UIWindow {
  override var isKeyWindow: Bool { true }
}
