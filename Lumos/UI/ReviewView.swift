import SwiftUI

/// Revue d'une photo vintage : choix du cadre, enregistrement, partage.
struct ReviewView: View {
    let model: CameraModel
    let photo: DevelopedPhoto
    @Environment(\.dismiss) private var dismiss

    @State private var frame: FrameStyle = .none
    @State private var preview: UIImage?
    @State private var saving = false
    @State private var saved = false
    @State private var shareImage: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer(minLength: 0)
                Group {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .shadow(color: .black.opacity(0.6), radius: 12, y: 6)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .padding(.horizontal, 20)
                .frame(maxHeight: .infinity)

                Text("\(photo.look.name) · \(photo.look.camera)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(FrameStyle.allCases) { style in
                            Button {
                                frame = style
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: style.symbol)
                                        .font(.system(size: 20))
                                        .frame(width: 54, height: 44)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(frame == style ? Theme.accent : Theme.panel))
                                        .foregroundStyle(frame == style ? Color.black : Color.white)
                                    Text(style.title)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(frame == style ? Color.white : Theme.secondaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                Button {
                    saving = true
                    model.save(photo, frame: frame) { ok in
                        saving = false
                        saved = ok
                    }
                } label: {
                    HStack {
                        if saving { ProgressView().tint(.black) }
                        Text(saved ? "Enregistrée ✓" : "Enregistrer dans Photos")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(saved ? Color.green : Theme.accent))
                    .foregroundStyle(.black)
                }
                .disabled(saving)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let preview {
                        ShareLink(item: Image(uiImage: preview), preview: SharePreview(photo.look.name, image: Image(uiImage: preview)))
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task(id: frame) {
            saved = false
            preview = await model.framedPreview(photo, frame: frame)
        }
        .onAppear { frame = model.frameStyle }
    }
}
