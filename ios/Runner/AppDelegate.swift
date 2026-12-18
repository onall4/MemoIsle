import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MemoIslePrivacyPlugin") {
      MemoIslePrivacyPlugin.register(with: registrar)
    }
  }
}

/// "memoisle/privacy" 通道的 iOS 实现。
///
/// copySensitive：把文本放入剪贴板时设置
///   - localOnly：不经"通用剪贴板"同步到同一 Apple ID 的其他设备；
///   - expirationDate：到期后系统自动清除。
final class MemoIslePrivacyPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "memoisle/privacy", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MemoIslePrivacyPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "copySensitive":
      guard let args = call.arguments as? [String: Any], let text = args["text"] as? String else {
        result(FlutterError(code: "bad_args", message: "missing text", details: nil))
        return
      }
      let seconds = (args["expireSeconds"] as? NSNumber)?.doubleValue ?? 0
      var options: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
      if seconds > 0 {
        options[.expirationDate] = Date().addingTimeInterval(seconds)
      }
      UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: options)
      result(true)
    case "setSecure":
      // iOS 没有公开的防截屏 API；多任务遮挡由 Flutter 层实现。
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
