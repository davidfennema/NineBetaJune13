import SwiftUI
import UniformTypeIdentifiers

@main
struct NineApp: App {
    @StateObject private var rollViewModel = RollViewModel()

    init() {
        print("[Nine] App entry loaded")
    }

    var body: some Scene {
        WindowGroup {
            RootView(viewModel: rollViewModel)
                .environmentObject(rollViewModel.access)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var access: RollAccess
    @ObservedObject var viewModel: RollViewModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nine.hasSeenIntro") private var hasSeenIntro = false
    @State private var launchDestination: LaunchDestination = .resolving
    @State private var routeDirection: RouteDirection = .forward
    @State private var isReturningFromReveal = false
    @State private var isReadyForImports = false
    @State private var openingIncoming = false
    @State private var pendingImportURL: URL?
    #if NINE_INBOX
    @State private var checkedInbox = false
    private var canCheckInbox: Bool {
        scenePhase == .active && isReadyForImports && !checkedInbox &&
        !viewModel.isTransferringRoll && viewModel.rollShareItem == nil &&
        viewModel.transferNotice == nil && !access.showingOffer && !viewModel.showsRollImporter
    }
    #endif
    private let routeAnimation = Animation.smooth(duration: 0.21, extraBounce: 0)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                switch launchDestination {
                case .resolving:
                    Color.black.ignoresSafeArea()
                case .intro:
                    IntroView(onBegin: completeIntro)
                case .home:
                    if showsCompletedRollScreen {
                        revealHomeContainer(width: geometry.size.width)
                    } else if showsDevelopingScreen {
                        resolvedScreen
                    } else {
                        homeCameraContainer(width: geometry.size.width)
                    }
                case .camera(let roll):
                    if roll.canPresentCamera {
                        homeCameraContainer(width: geometry.size.width)
                    } else if showsCompletedRollScreen {
                        revealHomeContainer(width: geometry.size.width)
                    } else if showsDevelopingScreen {
                        resolvedScreen
                    } else {
                        HomeView(
                            viewModel: viewModel,
                            onContinueRoll: showCamera,
                            onStartRoll: startRoll,
                            onOpenSavedRoll: openSavedRoll,
                            onOpenRoll: openStoredRoll
                        )
                    }
                case .reveal:
                    if showsCompletedRollScreen {
                        revealHomeContainer(width: geometry.size.width)
                    } else {
                        HomeView(
                            viewModel: viewModel,
                            onContinueRoll: showCamera,
                            onStartRoll: startRoll,
                            onOpenSavedRoll: openSavedRoll,
                            onOpenRoll: openStoredRoll
                        )
                    }
                }
            }
        }
        .onAppear {
            print("[Nine] Root view loaded · activeRoll exists: \(viewModel.activeRoll != nil)")
        }
        .task {
            guard case .resolving = launchDestination else { return }
            await viewModel.loadRolls()
            if let roll = await viewModel.resolveLaunchResumeRoll() {
                launchDestination = .camera(roll)
            } else if !hasSeenIntro {
                launchDestination = .intro
            } else {
                launchDestination = .home
            }
            isReadyForImports = true
            if let url = pendingImportURL {
                pendingImportURL = nil
                await receiveRoll(url)
            }
        }
        #if NINE_INBOX
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { checkedInbox = false }
        }
        .onChange(of: canCheckInbox, initial: true) { _, ready in
            guard ready else { return }
            Task { @MainActor in
                guard canCheckInbox else { return }
                checkedInbox = true
                guard let inbox = try? ShareInbox.shared() else { return }
                await viewModel.receiveStagedRolls(from: inbox)
            }
        }
        #endif
        .task { await access.listen() }
        .task(id: scenePhase) {
            if scenePhase == .active { await access.refresh() }
        }
        .sheet(isPresented: $access.showingOffer) {
            LifetimeOffer(access: access)
        }
        .onOpenURL { url in
            if isReadyForImports {
                Task { await receiveRoll(url) }
            } else {
                pendingImportURL = url
            }
        }
        .fileImporter(isPresented: $viewModel.showsRollImporter, allowedContentTypes: [.nineRoll]) { result in
            switch result {
            case .success(let url): Task { await receiveRoll(url) }
            case .failure(let error): viewModel.transferNotice = error.localizedDescription
            }
        }
        .sheet(item: $viewModel.rollShareItem, onDismiss: {
            Task {
                _ = await viewModel.finishRollShare()
            }
        }) { item in
            RollFileActivityView(item: item) { completed, error in
                viewModel.recordShareCompletion(completed: completed, error: error)
            }
        }
        .alert("Roll Sharing", isPresented: Binding(
            get: { viewModel.transferNotice != nil && viewModel.rollShareItem == nil },
            set: { if !$0 { viewModel.transferNotice = nil } }
        )) {
            Button("OK", role: .cancel) { viewModel.transferNotice = nil }
        } message: {
            Text(viewModel.transferNotice ?? "")
        }
        .overlay {
            if viewModel.isTransferringRoll || openingIncoming {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    ProgressView(openingIncoming ? "Opening roll…" : "Preparing roll…")
                        .font(NineType.body)
                        .tint(.white)
                        .padding(24)
                        .background(.black)
                }
                .accessibilityAddTraits(.isModal)
            } else if !showsDevelopingScreen, viewModel.transferNotice == nil,
                      !viewModel.incomingRolls.isEmpty {
                IncomingRollView(rolls: viewModel.incomingRolls, open: openIncoming) {
                    viewModel.dismissIncomingRolls()
                    if case .intro = launchDestination { completeIntro() }
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            Task {
                await viewModel.handleScenePhase(newPhase)
            }
        }
        .onChange(of: viewModel.activeRoll?.phase) { _, newPhase in
            guard newPhase == .complete,
                  let roll = viewModel.activeRoll else { return }
            routeDirection = .forward
            withAnimation(routeAnimation) {
                launchDestination = .reveal(roll)
            }
        }
    }

    private func homeCameraContainer(width: CGFloat) -> some View {
        ZStack {
            HomeView(
                viewModel: viewModel,
                onContinueRoll: showCamera,
                onStartRoll: startRoll,
                onOpenSavedRoll: openSavedRoll,
                onOpenRoll: openStoredRoll
            )
            .offset(x: homeOffset(width: width))
            .allowsHitTesting(isShowingHome)

            if hasCameraRoute {
                CameraView(viewModel: viewModel, onReturnHome: showHome)
                    .offset(x: cameraOffset(width: width))
                    .allowsHitTesting(isShowingCamera)
            }
        }
        .animation(routeAnimation, value: routeKey)
    }

    private func revealHomeContainer(width: CGFloat) -> some View {
        ZStack {
            HomeView(
                viewModel: viewModel,
                onContinueRoll: showCamera,
                onStartRoll: startRoll,
                onOpenSavedRoll: openSavedRoll,
                onOpenRoll: openStoredRoll
            )
            .offset(x: isShowingHome ? 0 : -width)
            .allowsHitTesting(isShowingHome && !isReturningFromReveal)

            RevealView(viewModel: viewModel, onReturnHome: showHomeFromReveal)
                .offset(x: isShowingHome ? width : 0)
                .allowsHitTesting(!isShowingHome)
        }
        .animation(routeAnimation, value: routeKey)
    }

    @ViewBuilder
    private var resolvedScreen: some View {
        if let roll = viewModel.activeRoll {
            switch roll.phase {
            case .firstPass, .secondPass:
                if roll.canPresentCamera {
                    CameraView(viewModel: viewModel, onReturnHome: showHome)
                } else {
                    HomeView(
                        viewModel: viewModel,
                        onContinueRoll: showCamera,
                        onStartRoll: startRoll,
                        onOpenSavedRoll: openSavedRoll,
                        onOpenRoll: openStoredRoll
                    )
                }
            case .awaitingSecondPass:
                CameraView(viewModel: viewModel, onReturnHome: showHome)
            case .developing:
                DevelopingView(viewModel: viewModel, onReturnHome: showHome)
            case .complete:
                RevealView(viewModel: viewModel, onReturnHome: showHomeFromReveal)
            }
        } else {
            HomeView(
                viewModel: viewModel,
                onContinueRoll: showCamera,
                onStartRoll: startRoll,
                onOpenSavedRoll: openSavedRoll,
                onOpenRoll: openStoredRoll
            )
        }
    }

    private func receiveRoll(_ url: URL) async {
        _ = await viewModel.importRollFile(url)
    }

    private func openIncoming(_ roll: Roll) {
        guard !openingIncoming else { return }
        openingIncoming = true
        viewModel.dismissIncomingRolls()
        hasSeenIntro = true
        // Only leave the current roll when the recipient opts to switch.
        viewModel.returnHome()
        launchDestination = .home
        if roll.phase == .complete {
            openStoredRoll(roll)
            openingIncoming = false
            return
        }
        Task { @MainActor in
            defer { openingIncoming = false }
            await viewModel.resumeSavedFirstPass(roll)
            guard viewModel.activeRoll?.id == roll.id else {
                viewModel.transferNotice = "Open this roll from Saved Rolls to try again."
                return
            }
            showCamera()
        }
    }

    private func showHomeFromReveal() {
        isReturningFromReveal = true
        routeDirection = .back
        withAnimation(routeAnimation) {
            launchDestination = .home
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(230))
            guard case .home = launchDestination else { return }
            viewModel.returnHome()
            isReturningFromReveal = false
        }
    }

    private func showHome() {
        viewModel.parkActiveRollForLibrary()
        routeDirection = .back
        withAnimation(routeAnimation) {
            launchDestination = .home
        }
    }

    private func showCamera() {
        viewModel.continueRoll()
        if let roll = viewModel.activeRoll, roll.canResumeWork {
            routeDirection = .forward
            withAnimation(routeAnimation) {
                launchDestination = .camera(roll)
            }
        }
    }

    private func openStoredRoll(_ roll: Roll) {
        viewModel.open(roll)
        guard viewModel.activeRoll?.phase == .complete else { return }
        routeDirection = .forward
        withAnimation(routeAnimation) {
            launchDestination = .reveal(roll)
        }
    }

    private func openSavedRoll(_ roll: Roll) async {
        await viewModel.resumeSavedFirstPass(roll)
        showCamera()
    }

    private func completeIntro() {
        hasSeenIntro = true
        routeDirection = .forward
        withAnimation(routeAnimation) {
            launchDestination = .home
        }
    }

    private func startRoll(mode: RollMode, discardingCurrentRoll: Bool) async {
        await beginRoll(mode: mode, discardingCurrentRoll: discardingCurrentRoll)
    }

    private func beginRoll(mode: RollMode, discardingCurrentRoll: Bool) async {
        guard access.canStart else { access.showingOffer = true; return }
        if discardingCurrentRoll {
            await viewModel.discardResumableAndStart(mode: mode)
        } else {
            await viewModel.startRoll(mode: mode)
        }
        guard viewModel.activeRoll != nil else { return }
        showCamera()
    }

    private var showsCompletedRollScreen: Bool {
        viewModel.activeRoll?.phase == .complete
    }

    private var showsDevelopingScreen: Bool {
        viewModel.activeRoll?.phase == .developing
    }

    private var hasCameraRoute: Bool {
        if let roll = viewModel.activeRoll, roll.canPresentCamera {
            return true
        }
        if case .camera(let roll) = launchDestination {
            return roll.canPresentCamera
        }
        return false
    }

    private var isShowingHome: Bool {
        if case .home = launchDestination { return true }
        return false
    }

    private var isShowingCamera: Bool {
        if case .camera = launchDestination { return true }
        return false
    }

    private var routeKey: String {
        "\(routeName)-\(routeDirection)"
    }

    private var routeName: String {
        switch launchDestination {
        case .resolving:
            return "resolving"
        case .intro:
            return "intro"
        case .home:
            return "home"
        case .camera:
            return "camera"
        case .reveal:
            return "reveal"
        }
    }

    private func homeOffset(width: CGFloat) -> CGFloat {
        guard !isShowingHome else { return 0 }
        return routeDirection == .forward ? -width : width
    }

    private func cameraOffset(width: CGFloat) -> CGFloat {
        guard !isShowingCamera else { return 0 }
        return routeDirection == .back ? width : -width
    }
}

private enum LaunchDestination {
    case resolving
    case intro
    case home
    case camera(Roll)
    case reveal(Roll)
}

private enum RouteDirection {
    case forward
    case back
}

private struct IncomingRollView: View {
    let rolls: [Roll]
    let open: (Roll) -> Void
    let later: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 22) {
                        NineCollaborationMark()
                            .frame(width: 56, height: 56)
                            .accessibilityHidden(true)
                        if rolls.count == 1, let roll = rolls.first {
                            let finished = roll.phase == .complete
                            Text(finished ? "Your roll is ready." : "Your turn.")
                                .font(NineType.screenTitle)
                                .accessibilityAddTraits(.isHeader)
                            Text(finished ? "Your nine double exposures are in Completed Rolls." :
                                    "Nine frames are waiting for your second pass.")
                                .foregroundStyle(.white.opacity(0.76))
                            NinePrimaryButton(title: finished ? "See What We Made" : "Begin Second Pass") {
                                open(roll)
                            }
                        } else {
                            Text("Shared rolls")
                                .font(NineType.screenTitle)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(rolls, id: \.id) { roll in
                                VStack(spacing: 8) {
                                    Text(roll.title).font(NineType.rollTitle)
                                    NinePrimaryButton(title: roll.phase == .complete ? "See What We Made" : "Begin Second Pass") {
                                        open(roll)
                                    }
                                }
                            }
                        }
                        Button("Save for Later", action: later)
                            .foregroundStyle(NineCollaborationMark.sky)
                            .frame(minHeight: 44)
                        if rolls.contains(where: { $0.phase != .complete }) {
                            Text("Finishing a friend’s roll is free. It won’t use one of your three rolls.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(32)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
        }
        .accessibilityAddTraits(.isModal)
    }
}
