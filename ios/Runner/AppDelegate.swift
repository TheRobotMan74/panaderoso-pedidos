import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Para avisarle a la app que agitaron el celular (lib/services/iphone_shake.dart).
  private var agitar: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Llave del mapa de Google (Info.plist). Solo sirve en esta app y solo para el mapa.
    // Siempre se pone algo: sin llave, el mapa de Google cierra la app en vez de salir vacío.
    let mapa = Bundle.main.object(forInfoDictionaryKey: "GoogleMapsApiKey") as? String
    GMSServices.provideAPIKey(mapa ?? "FALTA")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    agitar = FlutterMethodChannel(
      name: "panaderoso/agitar",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    NotificationCenter.default.addObserver(forName: .agitaron, object: nil, queue: .main) { [weak self] _ in
      self?.agitar?.invokeMethod("agitado", arguments: nil)
    }
  }
}

extension Notification.Name {
  static let agitaron = Notification.Name("PanaderosoAgitaron")
}

// El iPhone le avisa a la ventana cuando agitan el celular.
extension UIWindow {
  open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
    super.motionEnded(motion, with: event)
    guard motion == .motionShake else { return }
    NotificationCenter.default.post(name: .agitaron, object: nil)
  }
}
