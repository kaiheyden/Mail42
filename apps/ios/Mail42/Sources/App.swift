import SwiftUI
import UIKit
import UserNotifications

// UIKit-Start statt SwiftUI-`App`: nur so lässt sich die Farbe der Statusleiste je Ansicht wählen
// (weiß über dem schwarzen Kopf der Mailliste, dunkel auf der hellen Startseite).

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundMail.register()
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        BackgroundMail.registerActions()
        return true
    }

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
    /// Sanftes Einblenden beim Start (wie Android): erst schwarz, dann in 550 ms die erste Ansicht.
    @State private var faded = false

    private var dark: Bool {
        switch model.settings?.themeMode {
        case .dark?: return true
        case .light?: return false
        default: return system == .dark
        }
    }

    var body: some View {
        let p = dark || (model.screen == .settings && model.settingsDark)
            || (model.screen == .home && model.settings?.homeDark == true) ? model.paletteDark : model.palette
        ZStack(alignment: .bottom) {
            (faded ? p.background : Color.black).ignoresSafeArea()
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
                    .opacity(faded ? 1 : 0)
                    .onAppear {
                        if !faded { withAnimation(.easeOut(duration: animationsEnabled ? 0.55 : 0)) { faded = true } }
                    }
            }
            if let img = model.introDust {
                FineDustOverlay(image: img) { model.introDust = nil }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .zIndex(999)
            }
            if let t = model.toast {
                ToastView(toast: t) { withAnimation(Motion.spec) { model.toast = nil } }
                    .padding(.bottom, bottomInset(model.screen))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1000)
            }
        }
        .confirmationDialog("Wiederkehrender Termin", isPresented: Binding(
            get: { model.seriesQuestion != nil }, set: { if !$0 { model.seriesQuestion = nil } }
        ), titleVisibility: .visible, presenting: model.seriesQuestion) { ev in
            Button("Nur diesen") { model.openOccurrence(ev, whole: false) }
            Button("Ganze Serie") { model.openOccurrence(ev, whole: true) }
            Button("Abbrechen", role: .cancel) { model.seriesQuestion = nil }
        } message: { ev in
            Text("„\(ev.title)“ gehört zu einer Serie. Nur diesen einen Termin öffnen oder die ganze Serie?")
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
        // „Animationen aus“: jede Änderung sofort, ohne Bewegung (auch bei „Bewegung reduzieren“).
        .transaction { t in if model.animationsOff || UIAccessibility.isReduceMotionEnabled { t.animation = nil } }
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
        case .calendar: CalendarView()
        case let .event(box): EventEditor(box: box)
        case .outbox: OutboxView()
        case .planned: OutboxView(planned: true)
        case .attachments: AttachmentsView()
        case let .cleanup(from, to): CleanupView(from: from, to: to)
        case let .game(g): GameView(model: g)
        case let .rules(id): RulesView(fromMessage: id)
        case .contacts: ContactsView()
        case .filing: FilingView()
        }
    }

    private func transition(for screen: Screen) -> AnyTransition {
        let base = baseTransition(for: screen)
        // Zurück: die freigelegte Ansicht ist sofort da, nur die obere fährt hinaus.
        return model.popping && screen != .intro ? .asymmetric(insertion: .identity, removal: base) : base
    }

    private func baseTransition(for screen: Screen) -> AnyTransition {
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
        case .intro?, .bigThought?, .calendar?, .game?: return true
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
/// Früher lag dafür ein 22 pt breiter unsichtbarer Streifen ÜBER der Ansicht: der schluckte jeden Tipp auf
/// die linke Hälfte des Zurück-Knopfs (Kai 11.12.2026: „reagiert kaum“). Jetzt hört die Geste nur mit
/// (simultaneousGesture) und zählt nur, wenn sie am Rand beginnt; Tipps gehen ungehindert an die Knöpfe.
struct EdgeSwipeBack: ViewModifier {
    let action: () -> Void
    @State private var offset: CGFloat = 0
    @State private var active = false

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .onChanged { v in
                        if !active {
                            guard v.startLocation.x < 28, abs(v.translation.width) > abs(v.translation.height) else { return }
                            active = true
                        }
                        offset = max(0, v.translation.width)
                    }
                    .onEnded { v in
                        guard active else { return }
                        active = false
                        if v.translation.width > 90 || v.predictedEndTranslation.width > 220 {
                            // Kai 14.12.2026 (Kalender): nicht erst auf 0 zurückspringen und dann hinausschieben,
                            // das zuckte. Die Ansicht fährt von da weiter, wo der Finger sie losgelassen hat.
                            action()
                            // Bleibt die Ansicht stehen (z. B. Suche geschlossen), weich zurück an ihren Platz.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                withAnimation(Motion.spec) { offset = 0 }
                            }
                        } else {
                            withAnimation(Motion.spec) { offset = 0 }
                        }
                    }
            )
    }
}

extension View {
    func swipeBack(_ action: @escaping () -> Void) -> some View { modifier(EdgeSwipeBack(action: action)) }
}
