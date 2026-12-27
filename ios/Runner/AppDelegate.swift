import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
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
  }
}
