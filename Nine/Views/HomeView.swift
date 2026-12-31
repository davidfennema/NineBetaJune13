import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var access: RollAccess
    @ObservedObject var viewModel: RollViewModel
    var onContinueRoll: (() -> Void)?
    var onStartRoll: ((RollMode, Bool) async -> Void)?
    var onOpenSavedRoll: ((Roll) async -> Void)?
    var onOpenRoll: ((Roll) -> Void)?
    @State private var selectedMode: RollMode = .freeform
    @State private var replacementMode: RollMode = .freeform
    @State private var showsAbout = false
    @State private var showsStartOverConfirmation = false
    @State private var showsReplacementStylePicker = false
    @State private var rollPendingDeletion: Roll?
    @State private var targetingRoll = false

    var body: some View {
        let _ = print("[Nine] HomeView body rendered · activeRoll exists: \(viewModel.activeRoll != nil) · resumeState exists: \(viewModel.resumeState != nil)")

        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: NineSpacing.large) {
                    NineBrandMark()
                        .frame(width: 188, height: 188)
                        .padding(.top, NineSpacing.extraLarge * 2)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showsAbout = true
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("About Nine")

                    if viewModel.hasInProgressRoll {
                        resumeSection
                        startNewRollButton
                    } else {
                        createSection
                    }

                    Button {
                        viewModel.showsRollImporter = true
                    } label: {
                        NineSharingLabel(title: targetingRoll ? "Drop Shared Roll Here" : "Or Import Shared Roll")
                    }
                    .frame(minHeight: 44)
                    .disabled(viewModel.isTransferringRoll)

                    if !viewModel.savedFirstPassRolls.isEmpty {
                        savedRollsList
                    }

                    if !viewModel.storedRolls.isEmpty {
                        archiveList
                    }

                    if viewModel.persistenceError != nil {
                        RollRecoveryNotice(viewModel: viewModel)
                    } else if let statusMessage = viewModel.statusMessage {
                        Text(statusMessage)
                            .font(NineType.body)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(NineOpacity.dimmed))
                            .padding(.horizontal, NineLayout.horizontalScreenMargin)
                    }

                    Spacer(minLength: 60)
                }
                .padding(.horizontal, NineLayout.horizontalScreenMargin)
                .frame(maxWidth: .infinity)
            }
            .onDrop(of: [UTType.nineRoll], isTargeted: $targetingRoll) { providers in
                viewModel.acceptRollDrop(providers)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Link(destination: URL(string: "https://ninecamapp.com/privacy/")!) {
                    Text("Privacy Policy")
                        .font(NineType.body)
                        .foregroundStyle(.white.opacity(NineOpacity.dimmed))
                        .padding(.horizontal, NineLayout.horizontalScreenMargin)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .background(.black)
            }

            if showsStartOverConfirmation {
                ZStack {
                    Color.black
                        .opacity(NineOpacity.dialogScrim)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())

                    startOverConfirmationDialog
                        .padding(.horizontal, NineLayout.horizontalScreenMargin)
                }
                .transition(NineMotion.screenTransition)
                .zIndex(2)
            }

            if showsReplacementStylePicker {
                ZStack {
                    Color.black
                        .opacity(NineOpacity.dialogScrim)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())

                    replacementStyleDialog
                        .padding(.horizontal, NineLayout.horizontalScreenMargin)
                }
                .transition(NineMotion.screenTransition)
                .zIndex(3)
            }
        }
        .overlay {
            if let roll = rollPendingDeletion {
                ZStack {
                    Color.black.opacity(NineOpacity.dialogScrim)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                    NineDialogSurface {
                        VStack(spacing: NineSpacing.large) {
                            Text(roll.isSavedFirstPassRoll ? "Delete saved roll?" : "Delete completed roll?")
                                .font(NineType.rollTitle)
                                .foregroundStyle(.white.opacity(0.88))
                            Text(roll.isSavedFirstPassRoll
                                 ? "The exposures in this roll will be deleted."
                                 : "This roll will be removed from Nine. Photos already saved to your library will remain.")
                                .font(NineType.body)
                                .foregroundStyle(.white.opacity(0.58))
                                .multilineTextAlignment(.center)
                            NineSecondaryButton(title: "Cancel") {
                                rollPendingDeletion = nil
                            }
                            NinePrimaryButton(title: "Delete Roll") {
                                rollPendingDeletion = nil
                                withAnimation(NineMotion.standard) {
                                    viewModel.deleteStoredRoll(roll)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, NineLayout.horizontalScreenMargin)
                }
            }
        }
        .onAppear {
            print("[Nine] HomeView appeared")
        }
        .fullScreenCover(isPresented: $showsAbout) {
            IntroView {
                showsAbout = false
            }
        }
    }

    private var createSection: some View {
        VStack(spacing: NineSpacing.large) {
            modeSelection
            startNewRollButton
        }
        .padding(.top, NineLayout.decisionGroupOpticalOffset)
    }

    private var resumeSection: some View {
        VStack(spacing: NineSpacing.medium) {
            NineSecondaryButton(title: "Continue Roll") {
                onContinueRoll?()
            }
        }
    }

    private var startNewRollButton: some View {
        VStack(spacing: NineSpacing.medium) {
            if !access.canStart {
                NinePrimaryButton(title: "Unlock Unlimited Rolls") {
                    access.showingOffer = true
                }
            } else if viewModel.hasInProgressRoll {
                NineSecondaryButton(title: "Start New Roll") {
                    withAnimation(NineMotion.standard) {
                        showsStartOverConfirmation = true
                    }
                }
            } else {
                NinePrimaryButton(title: "Start New Roll") {
                    Task {
                        await onStartRoll?(selectedMode, false)
                    }
                }
            }
            if !access.unlimited && access.remaining > 0 {
                Button {
                    access.showingOffer = true
                } label: {
                    Text(access.remaining == 1 ? "1 free roll left  ·  Unlock Nine" : "\(access.remaining) free rolls left  ·  Unlock Nine")
                        .font(NineType.body)
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var startOverConfirmationDialog: some View {
        NineDialogSurface {
            VStack(spacing: NineSpacing.large) {
                VStack(spacing: NineSpacing.medium) {
                    Text("Discard unfinished first pass?")
                        .font(NineType.rollTitle)
                        .foregroundStyle(.white.opacity(0.88))

                    Text("This roll hasn't completed its first pass yet, so it can't be saved for later.")
                        .font(NineType.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.58))
                        .lineSpacing(3)
                }

                VStack(spacing: NineSpacing.medium) {
                    NineSecondaryButton(title: "Cancel") {
                        withAnimation(NineMotion.standard) {
                            showsStartOverConfirmation = false
                        }
                    }

                    NinePrimaryButton(title: "Discard Roll and Start Over") {
                        replacementMode = activeRollMode ?? selectedMode
                        withAnimation(NineMotion.standard) {
                            showsStartOverConfirmation = false
                            showsReplacementStylePicker = true
                        }
                    }
                }
            }
        }
    }

    private var replacementStyleDialog: some View {
        NineDialogSurface {
            VStack(spacing: NineSpacing.large) {
                Text("Choose Style")
                    .font(NineType.rollTitle)
                    .foregroundStyle(.white.opacity(0.86))

                replacementModeSelection

                NinePrimaryButton(title: "Begin Roll") {
                    selectedMode = replacementMode
                    withAnimation(NineMotion.standard) {
                        showsReplacementStylePicker = false
                    }
                    Task {
                        await onStartRoll?(replacementMode, true)
                    }
                }
            }
        }
    }

    private var modeSelection: some View {
        modeSelection(selectedMode: $selectedMode)
    }

    private var replacementModeSelection: some View {
        modeSelection(selectedMode: $replacementMode)
    }

    private func modeSelection(selectedMode: Binding<RollMode>) -> some View {
        VStack(alignment: .center, spacing: NineSpacing.small) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(118), spacing: NineSpacing.large, alignment: .center), count: 2),
                alignment: .center,
                spacing: NineSpacing.medium
            ) {
                ForEach(RollMode.allCases) { mode in
                    Button {
                        selectedMode.wrappedValue = mode
                    } label: {
                        ModeRadioRow(
                            title: mode.title,
                            isSelected: selectedMode.wrappedValue == mode
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.title)
                    .accessibilityHint(selectedMode.wrappedValue == mode ? "Selected roll style" : "Select roll style")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeRollMode: RollMode? {
        viewModel.activeRoll?.mode
            ?? viewModel.resumableRoll?.mode
            ?? viewModel.resumeState?.mode
    }

    private var savedRollsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved Rolls")
                .font(NineType.metadata)
                .tracking(1.2)
                .foregroundStyle(.white.opacity(NineOpacity.dimmed))

            List {
                ForEach(viewModel.savedFirstPassRolls) { roll in
                    Button {
                        guard !showsStartOverConfirmation else { return }
                        Task {
                            await onOpenSavedRoll?(roll)
                        }
                    } label: {
                        SavedFirstPassRollRow(roll: roll)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if roll.phase == .awaitingSecondPass {
                            Button {
                                Task { await viewModel.prepareRollShare(roll) }
                            } label: {
                                Label("Share First Pass", image: "RollCollaboration")
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            rollPendingDeletion = roll
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(viewModel.savedFirstPassRolls.count) * 86)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var archiveList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Completed Rolls")
                .font(NineType.metadata)
                .tracking(1.2)
                .foregroundStyle(.white.opacity(NineOpacity.dimmed))

            List {
                ForEach(viewModel.storedRolls) { roll in
                    Button {
                        guard !showsStartOverConfirmation else { return }
                        if let onOpenRoll {
                            onOpenRoll(roll)
                        } else {
                            viewModel.open(roll)
                        }
                    } label: {
                        ArchiveRollRow(roll: roll)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            rollPendingDeletion = roll
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(viewModel.storedRolls.count) * 86)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SavedFirstPassRollRow: View {
    let roll: Roll

    var body: some View {
        HStack(spacing: 12) {
            firstPassPreview

            VStack(alignment: .leading, spacing: 5) {
                Text(roll.title)
                    .font(NineType.archiveTitle)
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text((roll.isSharedRoll ? "Shared · " : "") + savedRollStatus)
                    .font(NineType.rollListStatus)
                    .foregroundStyle(.white.opacity(0.48))

                Text(roll.mode.title)
                    .font(NineType.rollListStyle)
                    .tracking(1.0)
                    .foregroundStyle(.white.opacity(0.34))
            }

            Spacer(minLength: 0)

            if roll.receivedFirstPass {
                ReceivedRollIcon()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .nineCardSurface()
        .contentShape(Rectangle())
    }

    private var savedRollStatus: String {
        if roll.phase == .developing { return "Ready to develop" }
        guard roll.phase == .secondPass else {
            return "Ready for second pass"
        }
        return "Second pass \(roll.secondPassImages.count)/\(Roll.frameCount)"
    }

    private var firstPassPreview: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(0..<Roll.frameCount, id: \.self) { index in
                if let frame = roll.firstPassImages[safe: index],
                   let image = FirstPassThumbnailRenderer.thumbnail(
                    for: frame,
                    rollID: roll.id,
                    mode: roll.mode,
                    side: 56
                   ) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .clipped()
                } else {
                    Rectangle()
                        .fill(.white.opacity(0.08))
                }
            }
        }
        .padding(3)
        .frame(width: 56, height: 56)
        .background(.white.opacity(0.035))
        .overlay {
            Rectangle()
                .stroke(.white.opacity(0.1), lineWidth: 1)
        }
        .clipped()
    }
}

private struct ReceivedRollIcon: View {
    var body: some View {
        NineCollaborationMark()
            .frame(width: 24, height: 24)
            .padding(.trailing, 11)
            .accessibilityElement()
            .accessibilityLabel("Received roll")
    }
}

private struct ModeRadioRow: View {
    let title: String
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(isSelected ? 0.9 : 0.36), lineWidth: 1.4)
                    .frame(width: 18, height: 18)

                if isSelected {
                    Circle()
                        .fill(.white.opacity(0.9))
                        .frame(width: 8, height: 8)
                }
            }
            .frame(width: 22, height: 22)

            Text(title)
                .font(NineType.body)
                .foregroundStyle(.white.opacity(isSelected ? 0.96 : 0.72))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(width: 118, alignment: .center)
        .frame(minHeight: 48, alignment: .center)
        .contentShape(Rectangle())
    }
}

private struct NineBrandMark: View {
    var body: some View {
        Image("NineBrandMark")
            .resizable()
            .scaledToFit()
        .accessibilityHidden(true)
    }
}

private struct ArchiveRollRow: View {
    let roll: Roll

    var body: some View {
        HStack(spacing: 12) {
            contactSheetPreview

            VStack(alignment: .leading, spacing: 5) {
                Text(roll.title)
                    .font(NineType.archiveTitle)
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(roll.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(NineType.rollListStatus)
                    .foregroundStyle(.white.opacity(0.48))

                Text(roll.mode.title)
                    .font(NineType.rollListStyle)
                    .tracking(1.0)
                    .foregroundStyle(.white.opacity(0.34))
            }

            Spacer(minLength: 0)

            if roll.importFingerprint != nil {
                ReceivedRollIcon()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .nineCardSurface()
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var contactSheetPreview: some View {
        if let image = roll.gridImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipped()
                .overlay {
                    Rectangle()
                        .stroke(.white.opacity(0.14), lineWidth: 1)
                }
        } else {
            MiniContactSheetPlaceholder()
                .frame(width: 56, height: 56)
        }
    }
}

private struct MiniContactSheetPlaceholder: View {
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(0..<Roll.frameCount, id: \.self) { _ in
                Rectangle()
                    .fill(.white.opacity(0.08))
            }
        }
        .padding(3)
        .background(.white.opacity(0.035))
        .overlay {
            Rectangle()
                .stroke(.white.opacity(0.1), lineWidth: 1)
        }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

struct LifetimeOffer: View {
    @ObservedObject var access: RollAccess
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: NineSpacing.large) {
                    NineBrandMark().frame(width: 120, height: 120)
                    Text("Unlimited Rolls")
                        .font(NineType.screenTitle)
                    Text("Unlock Nine for life with a single purchase.\nNo subscription.")
                    if access.remaining == 0 {
                        Text("You’ve used all three free rolls. You can still finish saved and shared rolls, view your photos and export them anytime.")
                    } else {
                        Text("Your first three rolls are free. A roll counts when you finish its first nine frames. Rolls you receive are always free.")
                    }
                    if access.pending {
                        Text("Your purchase is awaiting approval.")
                    } else if let price = access.product?.displayPrice, access.verifiedApp {
                        NinePrimaryButton(title: "Unlock for " + price, isDisabled: access.busy) {
                            Task { await access.purchase() }
                        }
                    } else if !access.busy {
                        NineSecondaryButton(title: "Try Again") {
                            Task { await access.loadOffer() }
                        }
                    }
                    if access.busy { ProgressView().tint(.white) }
                    if let note = access.note {
                        Text(note).font(NineType.body)
                    }
                    VStack(spacing: 4) {
                        Text("Already bought Nine? Your original purchase includes unlimited rolls.")
                            .font(NineType.body)
                            .foregroundStyle(.secondary)
                        Button("Restore Purchases") {
                            Task { await access.restore() }
                        }
                        .frame(minHeight: 44)
                        .disabled(access.busy)
                    }
                }
                .font(.body)
                .multilineTextAlignment(.center)
                .padding(NineLayout.margin)
            }
            .background(Color.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .task { await access.loadOffer() }
    }
}
