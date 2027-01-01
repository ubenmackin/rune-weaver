// Rune Weaver iOS — User & assistant message bubbles with GFM Markdown (Textual), reasoning, tools, and authenticated media.

import SwiftUI
import Textual
import UIKit

struct MessageBubbleView: View {
    let message: MessageDTO
    let toolActions: [ToolActionDTO]
    let apiClient: RuneWeaverAPIClient

    @State private var showReasoning = false
    @State private var showTools = false

    private var isUser: Bool { message.role == "user" }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 42) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                if let media = message.media, !media.isEmpty {
                    mediaStrip(media)
                }

                if !isUser, let reasoning = message.reasoning, !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    reasoningDisclosure(reasoning)
                }

                if !isUser, !toolActions.isEmpty {
                    toolActivityDisclosure(toolActions)
                }

                if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if isUser {
                        Text(message.content)
                            .font(.system(size: 14.5))
                            .foregroundStyle(.white)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                RWColors.accentViolet,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                    } else {
                        StructuredText(markdown: MarkdownSanitizer.normalize(message.content))
                            .font(.system(size: 14.5))
                            .foregroundStyle(RWColors.textPrimary)
                            .tint(RWColors.accentViolet)
                            .environment(\.openURL, OpenURLAction { url in
                                MarkdownSanitizer.isSafeExternalURL(url) ? .systemAction : .discarded
                            })
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(RWColors.bgCard)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(RWColors.hairline, lineWidth: 1)
                            )
                    }
                }
            }
            if !isUser { Spacer(minLength: 28) }
        }
    }

    private func mediaStrip(_ items: [MediaReferenceDTO]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    if item.isImage {
                        AuthenticatedMediaImage(mediaID: item.id, apiClient: apiClient)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(RWColors.accentViolet)
                            Text(item.fileName)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    private func reasoningDisclosure(_ reasoning: String) -> some View {
        DisclosureGroup("Reasoning", isExpanded: $showReasoning) {
            Text(reasoning)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(RWColors.textSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(RWColors.textTertiary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RWColors.bgPanel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func toolActivityDisclosure(_ actions: [ToolActionDTO]) -> some View {
        DisclosureGroup("Tools (\(actions.count))", isExpanded: $showTools) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(actions) { action in
                    HStack(spacing: 6) {
                        if action.result == nil {
                            ProgressView()
                                .scaleEffect(0.6)
                        } else {
                            RWStatusDot(color: action.result?.isError == true ? RWColors.dotRed : RWColors.dotGreen)
                        }
                        Text(action.toolName)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(RWColors.textPrimary)
                        Spacer()
                        if let output = action.result?.output, !output.isEmpty {
                            Text(output.prefix(40))
                                .font(.system(size: 10.5))
                                .foregroundStyle(RWColors.textTertiary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(RWColors.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RWColors.bgPanel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Downloads and caches Bearer-authenticated media images from `GET /media/:id`.
struct AuthenticatedMediaImage: View {
    let mediaID: UUID
    let apiClient: RuneWeaverAPIClient

    @State private var image: UIImage?
    @State private var failed = false

    private static let cache = NSCache<NSUUID, UIImage>()

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 180, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if failed {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RWColors.bgSurface)
                    .frame(width: 140, height: 96)
                    .overlay {
                        Image(systemName: "photo.badge.exclamationmark")
                            .foregroundStyle(RWColors.textTertiary)
                    }
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RWColors.bgSurface)
                    .frame(width: 140, height: 96)
                    .overlay { ProgressView() }
            }
        }
        .task(id: mediaID) {
            if let cached = Self.cache.object(forKey: mediaID as NSUUID) {
                image = cached
                return
            }
            do {
                let data = try await apiClient.fetchMediaData(id: mediaID)
                if let decoded = UIImage(data: data) {
                    Self.cache.setObject(decoded, forKey: mediaID as NSUUID)
                    image = decoded
                } else {
                    failed = true
                }
            } catch {
                failed = true
            }
        }
    }
}
