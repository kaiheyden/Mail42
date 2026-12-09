import SwiftUI
import UIKit

// UIKit-Start statt SwiftUI-`App`: nur so lässt sich die Farbe der Statusleiste je Ansicht wählen
// (weiß über dem schwarzen Kopf der Mailliste, dunkel auf der hellen Startseite).

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let host = RootHost(rootView: AnyView(RootView().environmentObject(AppModel.shared)))
        RootHost.current = host
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        Task { @MainActor in AppModel.shared.start() }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        Task { @MainActor in AppModel.shared.becameActive() }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        Task { @MainActor in AppModel.shared.wentBackground() }
    }
}

/// Hält die SwiftUI-Oberfläche und bestimmt die Farbe der Statusleiste.
final class RootHost: UIHostingController<AnyView> {
    static weak var current: RootHost?
    static var light = true {
        didSet { if light != oldValue { current?.setNeedsStatusBarAppearanceUpdate() } }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { Self.light ? .lightContent : .darkContent }
}

/// Zeigt die oberste Ansicht des Stapels; dazu Meldungen unten und die Farben je nach hell/dunkel.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var system

    private var dark: Bool {
        switch model.settings?.themeMode {
        case .dark?: return true
        case .light?: return false
        default: return system == .dark
        }
    }

    var body: some View {
        let p = dark || (model.screen == .settings && model.settingsDark) ? model.paletteDark : model.palette
        ZStack(alignment: .bottom) {
            p.background.ignoresSafeArea()
            if !model.startError.isEmpty {
                VStack(spacing: 12) {
                    Text("Mail42 konnte nicht starten").font(.headline)
                    Text(model.startError).font(.subheadline).multilineTextAlignment(.center)
                }
                .padding(30)
            } else if !model.ready {
                Color.black.ignoresSafeArea()
            } else if let screen = model.screen {
                content(screen)
                    .id(screen.key)
                    .transition(transition(for: screen))
                    .zIndex(Double(model.stack.count))
            }
            if let t = model.toast {
                ToastView(toast: t) { withAnimation(Motion.spec) { model.toast = nil } }
                    .padding(.bottom, bottomInset(model.screen))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1000)
            }
        }
        .overlay(alignment: .leading) {
            // Vom linken Rand wischen geht zurück, wie in jeder iPhone-App.
            if let s = model.screen, s.swipesBack {
                Color.clear.frame(width: 22).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { v in
                        if v.translation.width > 70 && abs(v.translation.height) < 120 { model.back() }
                    })
            }
        }
        .environment(\.palette, p)
        .environment(\.playful, model.playful)
        // Schlichte Knöpfe überall: sonst zeichnet „Tastenformen“ (Bedienungshilfen) Unterstriche und
        // Flächen in die eigenen Leisten. Schriftgrößen regelt Mail42 selbst (Einstellungen › Aussehen).
        .buttonStyle(FullTap())
        .dynamicTypeSize(.large)
        .preferredColorScheme(model.settings?.themeMode == .system || model.settings == nil ? nil : (dark ? .dark : .light))
        .onChange(of: dark) { d in model.readerDark = d }
        .onChange(of: lightStatusBar(p)) { RootHost.light = $0 }
        .onAppear { RootHost.light = lightStatusBar(p) }
    }

    @ViewBuilder
    private func content(_ screen: Screen) -> some View {
        switch screen {
        case .intro:
            IntroView(spec: AppCore.engine.intro()) { model.finishIntro() }
        case .welcome: WelcomeView()
        case .home: HomeView()
        case .mail: MailListView()
        case let .reader(id): ReaderView(id: id)
        case let .compose(box): ComposeView(box: box)
        case .settings: SettingsView()
        case .addAccount: AddAccountView()
        case .bigThought: BigThoughtView(model: BigThoughtModel.shared)
        }
    }

    private func transition(for screen: Screen) -> AnyTransition {
        if !model.playful || !animationsEnabled { return .opacity }
        switch screen {
        case .intro, .home, .welcome: return .opacity
        case .bigThought: return .opacity.combined(with: .scale(scale: 1.04))
        case .compose: return .move(edge: .bottom)
        default: return .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing))
        }
    }

    /// Weiße Schrift oben, wo der Kopf schwarz ist oder alles dunkel.
    private func lightStatusBar(_ p: Palette) -> Bool {
        if p.dark || !model.ready { return true }
        switch model.screen {
        case .mail?: return !model.selecting
        case .intro?, .bigThought?: return true
        default: return false
        }
    }

    private func bottomInset(_ screen: Screen?) -> CGFloat {
        switch screen {
        case .reader?: return 70
        case .mail?: return 80
        default: return 16
        }
    }
}

/// Wischen vom linken Rand geht eine Ansicht zurück (wie überall am iPhone).
struct EdgeSwipeBack: ViewModifier {
    let action: () -> Void
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(alignment: .leading) {
                Color.clear.frame(width: 22).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { v in offset = max(0, v.translation.width) }
                            .onEnded { v in
                                if v.translation.width > 90 || v.predictedEndTranslation.width > 220 {
                                    offset = 0
                                    action()
                                } else {
                                    withAnimation(Motion.spec) { offset = 0 }
                                }
                            }
                    )
            }
    }
}

extension View {
    func swipeBack(_ action: @escaping () -> Void) -> some View { modifier(EdgeSwipeBack(action: action)) }
}
