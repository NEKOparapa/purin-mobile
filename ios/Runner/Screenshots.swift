import Flutter

final class Screenshots: NSObject {
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "dev.purin/screenshots", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      if call.method == "configure" {
        reply(["access": "unsupported", "pending": 0])
      } else {
        reply(FlutterMethodNotImplemented)
      }
    }
  }
}
