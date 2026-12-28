// Rune Weaver Dashboard — Inline rendering of stored message media references (images, PDFs, text files).

import { useState } from "react";
import type { MediaReferenceDTO } from "../../api";

// One stored attachment inline: images render scaled with a per-item broken
// fallback; documents open the stored bytes in a new tab.
function MessageMediaItem({ media }: { media: MediaReferenceDTO }) {
  const [broken, setBroken] = useState(false);
  if (media.kind === "image") {
    if (broken) {
      return (
        <span className="chat-media-missing">
          [attachment unavailable: {media.fileName}]
        </span>
      );
    }
    return (
      <img
        src={`/media/${media.id}`}
        alt={media.fileName}
        className="chat-media-img"
        loading="lazy"
        onError={() => setBroken(true)}
      />
    );
  }
  const label = media.kind === "pdf" ? "PDF · " : "TXT · ";
  return (
    <a
      className="chat-media-file"
      href={`/media/${media.id}`}
      target="_blank"
      rel="noreferrer"
    >
      {label + media.fileName}
    </a>
  );
}

// Renders a message's stored media references in order: user bubbles show
// attachments above the text, assistant bubbles below it.
export default function MessageMedia({ media }: { media: MediaReferenceDTO[] }) {
  return (
    <>
      {media.map((ref) => (
        <MessageMediaItem key={ref.id} media={ref} />
      ))}
    </>
  );
}
