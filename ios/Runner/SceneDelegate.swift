import Flutter
import UIKit

// Going to the background, the app asks iOS for time to run on: the Dart side has the machine saved then
// (lib/main.dart), which takes about half a second; without it iOS stops the process first. The task ends when the
// machine reports the save done (e72_saved of the library, found at run time) or after 15 s.
class SceneDelegate: FlutterSceneDelegate {
  private var task: UIBackgroundTaskIdentifier = .invalid

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "e72-save") { [weak self] in self?.finish() }
    typealias Saved = @convention(c) () -> Int32
    let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "e72_saved")   // RTLD_DEFAULT
    let saved = sym.map { unsafeBitCast($0, to: Saved.self) }
    let start = Date()
    func poll() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        guard let self = self, self.task != .invalid else { return }
        let waited = Date().timeIntervalSince(start)
        if waited > 15 || (waited > 1 && (saved?() ?? 1) != 0) { self.finish() } else { poll() }
      }
    }
    poll()
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    finish()
  }

  private func finish() {
    if task != .invalid {
      UIApplication.shared.endBackgroundTask(task)
      task = .invalid
    }
  }
}
