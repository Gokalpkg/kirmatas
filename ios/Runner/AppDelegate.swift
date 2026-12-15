import AppTrackingTransparency
import Flutter
import UIKit

class MainFlutterViewController: FlutterViewController {
  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
    return [.bottom, .all]
  }

  override var prefersHomeIndicatorAutoHidden: Bool {
    return true
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var attChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KirmatasTrackingPermission") {
      let channel = FlutterMethodChannel(
        name: "kirmatas/tracking_permission",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "requestTrackingAuthorization":
          AppDelegate.requestTrackingWhenActive(result: result, attemptsLeft: 40)
        case "trackingAuthorizationStatus":
          if #available(iOS 14, *) {
            result(Int(ATTrackingManager.trackingAuthorizationStatus.rawValue))
          } else {
            result(3)
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      attChannel = channel
    }
  }

  /// The ATT prompt is silently ignored by iOS unless the app is in the `.active` state,
  /// so wait (max ~10s) for activation before requesting.
  private static func requestTrackingWhenActive(result: @escaping FlutterResult, attemptsLeft: Int) {
    guard #available(iOS 14, *) else {
      result(3)
      return
    }
    DispatchQueue.main.async {
      if ATTrackingManager.trackingAuthorizationStatus != .notDetermined {
        result(Int(ATTrackingManager.trackingAuthorizationStatus.rawValue))
        return
      }
      if UIApplication.shared.applicationState == .active || attemptsLeft <= 0 {
        ATTrackingManager.requestTrackingAuthorization { status in
          DispatchQueue.main.async { result(Int(status.rawValue)) }
        }
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
          requestTrackingWhenActive(result: result, attemptsLeft: attemptsLeft - 1)
        }
      }
    }
  }
}
