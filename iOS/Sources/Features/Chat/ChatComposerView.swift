// Rune Weaver iOS — Multi-line chat composer with PhotosPicker, file importer, Voice trigger, and Stop/Steer.

import OSLog
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private let composerLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "ChatComposer")

struct ChatComposerView: View {
    @Bindable var store: AppStore
    @Binding var draftText: String
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false

    private var chat: ChatStore { store.chatStore }

    private var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !chat.stagedAttachments.isEmpty
    }

    var body: some View {
        VStack(spacing: 8) {
            if !chat.stagedAttachments.isEmpty {
                stagedAttachmentsBar
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Photo Library", systemImage: "photo")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Attach File or PDF", systemImage: "doc")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RWColors.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(RWColors.bgSurface, in: Circle())
                }
                .accessibilityLabel("Add attachment")

                TextField("Message Weaver…", text: $draftText, axis: .vertical)
                    .lineLimit(1 ... 5)
                    .font(.system(size: 14.5))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(RWColors.hairline, lineWidth: 1)
                    )

                if chat.isStreaming, !canSend {
                    Button {
                        Task { await chat.cancelTurn() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(RWColors.dotRed, in: Circle())
                    }
                    .accessibilityLabel("Stop generating")
                } else if canSend {
                    Button {
                        let text = draftText
                        draftText = ""
                        Task { await chat.sendMessage(text: text) }
                    } label: {
                        Group {
                            if chat.isUploadingMedia {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: chat.isStreaming ? "arrow.triangle.branch" : "arrow.up")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .background(RWColors.accentViolet, in: Circle())
                    }
                    .disabled(chat.isUploadingMedia)
                    .accessibilityLabel(chat.isStreaming ? "Steer response" : "Send message")
                } else {
                    Button {
                        store.showVoicePlaceholder = true
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(RWColors.accentViolet, in: Circle())
                    }
                    .accessibilityLabel("Open Voice Mode")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RWColors.bgPanel)
        .overlay(alignment: .top) { RWColors.hairline.frame(height: 1) }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotos,
            maxSelectionCount: ClientMediaLimits.maxAttachmentsPerMessage,
            matching: .images
        )
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    do {
                        if let data = try await item.loadTransferable(type: Data.self) {
                            let fileName = "photo-\(UUID().uuidString.prefix(6)).jpg"
                            _ = chat.stageAttachment(
                                StagedAttachment(fileName: fileName, data: data, isImage: true, isPDF: false)
                            )
                        }
                    } catch {
                        composerLogger.warning("Failed to load selected photo: \(error.localizedDescription, privacy: .public)")
                        chat.threadError = "Could not load selected photo: \(error.localizedDescription)"
                    }
                }
                selectedPhotos = []
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .plainText, .image],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result else { return }
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let data: Data
                do {
                    data = try Data(contentsOf: url)
                } catch {
                    composerLogger.warning("Failed to read file \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    chat.threadError = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
                    continue
                }
                let ext = url.pathExtension.lowercased()
                let isPDF = ext == "pdf"
                let isImage = ["png", "jpg", "jpeg", "heic", "webp"].contains(ext)
                _ = chat.stageAttachment(
                    StagedAttachment(fileName: url.lastPathComponent, data: data, isImage: isImage, isPDF: isPDF)
                )
            }
        }
    }

    private var stagedAttachmentsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chat.stagedAttachments) { attachment in
                    HStack(spacing: 6) {
                        Image(systemName: attachment.isImage ? "photo" : "doc")
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.accentViolet)
                        Text(attachment.fileName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(RWColors.textPrimary)
                            .lineLimit(1)
                        Button {
                            chat.removeAttachment(id: attachment.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RWColors.bgSurface, in: Capsule())
                }
            }
        }
    }
}
