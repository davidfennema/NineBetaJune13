import SwiftUI
import UIKit

struct SharePreviewView: View {
    let item: SharePreviewItem
    let onDismiss: () -> Void

    @State private var showsShareSheet = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 22) {
                    HStack {
                        NineBackButton(action: onDismiss)
                        Spacer()
                    }

                    Image(uiImage: item.image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 440)
                        .background(.white.opacity(0.035))
                        .overlay {
                            Rectangle().stroke(.white.opacity(0.08), lineWidth: 1)
                        }

                    Text(item.title)
                        .font(NineType.rollTitle)
                        .tracking(0.2)
                        .foregroundStyle(.white.opacity(0.94))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.74)

                    NinePrimaryButton(title: "Share") {
                        withAnimation(NineMotion.quick) {
                            showsShareSheet = true
                        }
                    }
                }
                .transition(NineMotion.screenTransition)
                .padding(.horizontal, NineLayout.horizontalScreenMargin)
                .padding(.top, NineLayout.headerTopSpacing)
                .padding(.bottom, NineLayout.margin)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.large])
        .sheet(isPresented: $showsShareSheet) {
            ActivityView(activityItems: [item.image])
                .ignoresSafeArea()
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}


private final class RollSharingInstructions: NSObject, UIActivityItemSource {
    private let message: String
    private let mailMessage: String

    init(kind: NineRollDocument.Kind) {
        let greeting: String
        switch kind {
        case .firstPass:
            greeting = "I’ve shot nine frames. Your turn!"
        case .completed:
            greeting = "Our roll is developed! Come see what we made together."
        }

        func invitation(_ steps: String) -> String {
            """
            \(greeting)

            \(steps)
            Don’t have Nine? Your first three rolls are free.
            ninecamapp.com
            """
        }
        message = invitation("Press and hold the roll, tap More…, then Share. Choose Nine Camera.")
        mailMessage = invitation("Press and hold the roll, then tap Share. Choose Nine Camera.")
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        message
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        // Keep AirDrop, Save to Files and other file destinations attachment-only.
        if activityType == .mail { return mailMessage }
        return activityType == .message ? message : nil
    }
}

struct RollFileActivityView: UIViewControllerRepresentable {
    let item: NineRollShareItem
    let onCompletion: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [item.url, RollSharingInstructions(kind: item.kind)],
            applicationActivities: nil
        )
        controller.completionWithItemsHandler = { _, completed, _, error in
            DispatchQueue.main.async { onCompletion(completed, error) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
