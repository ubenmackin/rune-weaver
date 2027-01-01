// Rune Weaver Dashboard — Pure helpers preserving chat history across approval/question resumes, reloads, and reconnects.

import {
  textContainsPlaceholderForCall,
  type ChatSegment,
  type MediaReferenceDTO,
  type ToolAction,
  type ToolResult,
} from "../../api";
import {
  appendToolStartToSegments,
  commitCancelledMessage,
  deduplicateToolActionsByCallID,
  filterUncoveredText,
  flatActionsFromSegments,
  flatTextFromSegments,
  updateToolEndInSegments,
} from "./chatTimeline";
import {
  MAX_MESSAGES,
  WAITING_PREFIX,
  type InFlightTurn,
  type MessageItem,
} from "./chatTypes";

// Recovers arguments and round metadata for a parked pending tool call before
// removeResumedCallFromMessages strips it on a direct tool_end frame (such as
// question.ask, engine.continue, desktop.resume, or denied approvals).
export function findPendingActionMeta(
  messages: MessageItem[],
  callID: string,
): { argumentsJSON: string; roundIndex?: number } | null {
  if (!callID) return null;
  for (let i = messages.length - 1; i >= 0; i--) {
    const message = messages[i];
    if (message.role !== "assistant") continue;
    if (message.segments && message.segments.length > 0) {
      for (let s = message.segments.length - 1; s >= 0; s--) {
        const seg = message.segments[s];
        if (seg.kind !== "tools") continue;
        for (let a = seg.actions.length - 1; a >= 0; a--) {
          const action = seg.actions[a];
          if (action.callID === callID) {
            return {
              argumentsJSON: action.argumentsJSON || "{}",
              ...(typeof action.roundIndex === "number"
                ? { roundIndex: action.roundIndex }
                : {}),
            };
          }
        }
      }
    }
    if (message.toolActions && message.toolActions.length > 0) {
      for (let a = message.toolActions.length - 1; a >= 0; a--) {
        const action = message.toolActions[a];
        if (action.callID === callID) {
          return {
            argumentsJSON: action.argumentsJSON || "{}",
            ...(typeof action.roundIndex === "number"
              ? { roundIndex: action.roundIndex }
              : {}),
          };
        }
      }
    }
  }
  return null;
}

// Applies a tool_end frame to inFlightTurn even when inFlightTurn is null or
// does not yet contain callID (for example question.ask or one-shot resumes
// that emit tool_end without a preceding tool_start).
export function applyToolEndToInFlightTurn(
  prev: InFlightTurn | null,
  callID: string,
  toolName: string,
  result: ToolResult | null,
  roundIndex?: number,
  fallbackArgsJSON?: string,
): InFlightTurn {
  const completedAction: ToolAction = {
    callID,
    toolName,
    argumentsJSON: fallbackArgsJSON ?? "{}",
    result,
    ...(roundIndex !== undefined ? { roundIndex } : {}),
  };

  if (!prev) {
    return {
      toolActions: [completedAction],
      text: "",
      held: "",
      segments: [{ kind: "tools", actions: [completedAction] }],
    };
  }

  const hasMatch = prev.toolActions.some((action) => action.callID === callID);
  if (hasMatch) {
    return {
      ...prev,
      toolActions: prev.toolActions.map((action) =>
        action.callID === callID
          ? {
              ...action,
              result,
              ...(roundIndex !== undefined ? { roundIndex } : {}),
            }
          : action,
      ),
      segments: updateToolEndInSegments(
        prev.segments,
        callID,
        toolName,
        result,
        roundIndex,
      ),
    };
  }

  const fallbackIndex = prev.toolActions.findIndex(
    (action) => !action.result && action.toolName === toolName,
  );
  if (fallbackIndex !== -1) {
    return {
      ...prev,
      toolActions: prev.toolActions.map((action, index) =>
        index === fallbackIndex
          ? {
              ...action,
              result,
              ...(roundIndex !== undefined ? { roundIndex } : {}),
            }
          : action,
      ),
      segments: updateToolEndInSegments(
        prev.segments,
        callID,
        toolName,
        result,
        roundIndex,
      ),
    };
  }

  return {
    ...prev,
    toolActions: [...prev.toolActions, completedAction],
    segments: appendToolStartToSegments(prev.segments, completedAction),
  };
}

function segmentsForMessage(message: MessageItem): ChatSegment[] {
  if (message.segments && message.segments.length > 0) {
    return message.segments;
  }
  const built: ChatSegment[] = [];
  if (message.toolActions && message.toolActions.length > 0) {
    built.push({ kind: "tools", actions: message.toolActions });
  }
  if (message.text.trim().length > 0) {
    built.push({ kind: "text", text: message.text });
  }
  return built;
}

function lastSegmentOfKind(
  segments: ChatSegment[],
  kind: "thought" | "text",
): Extract<ChatSegment, { kind: "thought" | "text" }> | undefined {
  for (let i = segments.length - 1; i >= 0; i--) {
    const seg = segments[i];
    if (seg.kind === kind) return seg;
  }
  return undefined;
}

function mergeMediaLists(
  first: MediaReferenceDTO[],
  second: MediaReferenceDTO[] | undefined,
): MediaReferenceDTO[] {
  if (!second || second.length === 0) return first;
  const seen = new Set(first.map((item) => item.id));
  const merged = [...first];
  for (const item of second) {
    if (!seen.has(item.id)) {
      seen.add(item.id);
      merged.push(item);
    }
  }
  return merged;
}

// Commits a terminal done message while preserving pre-approval/pre-question
// thoughts, prose, completed tool rounds, and media from trailing assistant
// message(s) that share callIDs with the resumed done frame.
export function commitDoneMessagePreservingHistory(
  prev: MessageItem[],
  finalMsg: MessageItem,
  finalActions: ToolAction[],
  isParked: boolean,
): MessageItem[] {
  let lastUserIdx = -1;
  for (let i = prev.length - 1; i >= 0; i--) {
    if (prev[i].role === "user") {
      lastUserIdx = i;
      break;
    }
  }
  const earlier = prev.slice(0, lastUserIdx + 1);
  const trailing = prev.slice(lastUserIdx + 1);

  const overlaps = (m: MessageItem): boolean =>
    m.role === "assistant" &&
    finalActions.length > 0 &&
    ((m.toolActions?.some((a) =>
      finalActions.some((fa) => fa.callID && fa.callID === a.callID),
    ) ??
      false) ||
      finalActions.some(
        (fa) => fa.callID && textContainsPlaceholderForCall(m.text, fa.callID),
      ));

  const hasOverlap = trailing.some(overlaps);
  if (!hasOverlap) {
    return isParked
      ? [...prev, finalMsg].slice(-MAX_MESSAGES)
      : commitCancelledMessage(prev, finalMsg);
  }

  const byCallID = new Map<string, ToolAction>();
  for (const action of finalActions) {
    if (action.callID) byCallID.set(action.callID, action);
  }
  const coveredCallIDs = new Set(byCallID.keys());

  const keptTrailing: MessageItem[] = [];
  const preservedSegments: ChatSegment[] = [];
  let preservedMedia: MediaReferenceDTO[] = [];
  let preservedRecall: MessageItem["recallDiagnostics"] | undefined;
  const placedCallIDs = new Set<string>();

  for (const m of trailing) {
    if (!overlaps(m)) {
      keptTrailing.push(m);
      continue;
    }
    if (m.media && m.media.length > 0) {
      preservedMedia = mergeMediaLists(preservedMedia, m.media);
    }
    if (!preservedRecall && m.recallDiagnostics) {
      preservedRecall = m.recallDiagnostics;
    }
    for (const seg of segmentsForMessage(m)) {
      if (seg.kind === "thought") {
        const trimmed = seg.text.trim();
        if (trimmed.length === 0) continue;
        const lastThought = lastSegmentOfKind(preservedSegments, "thought");
        if (lastThought && lastThought.text.trim() === trimmed) continue;
        preservedSegments.push({ kind: "thought", text: seg.text });
      } else if (seg.kind === "text") {
        if (seg.text.trim().startsWith(WAITING_PREFIX)) continue;
        const uncovered = filterUncoveredText(seg.text, coveredCallIDs);
        if (uncovered.length > 0) {
          preservedSegments.push({ kind: "text", text: uncovered });
        }
      } else if (seg.kind === "tools") {
        const upgraded = deduplicateToolActionsByCallID(
          seg.actions.map((a) =>
            a.callID && byCallID.has(a.callID)
              ? { ...byCallID.get(a.callID)! }
              : { ...a },
          ),
        );
        const remaining = upgraded.filter((a) => {
          if (!a.callID) return true;
          if (placedCallIDs.has(a.callID)) return false;
          placedCallIDs.add(a.callID);
          return true;
        });
        if (remaining.length > 0) {
          preservedSegments.push({ kind: "tools", actions: remaining });
        }
      }
    }
  }

  for (const seg of segmentsForMessage(finalMsg)) {
    if (seg.kind === "tools") {
      const remaining = seg.actions.filter((a) => {
        if (!a.callID) return true;
        if (placedCallIDs.has(a.callID)) return false;
        placedCallIDs.add(a.callID);
        return true;
      });
      if (remaining.length > 0) {
        preservedSegments.push({ kind: "tools", actions: remaining });
      }
    } else if (seg.kind === "thought") {
      const trimmed = seg.text.trim();
      if (trimmed.length === 0) continue;
      const lastThought = lastSegmentOfKind(preservedSegments, "thought");
      if (lastThought && lastThought.text.trim() === trimmed) continue;
      preservedSegments.push({ kind: "thought", text: seg.text });
    } else if (seg.kind === "text") {
      const trimmed = seg.text.trim();
      if (trimmed.length === 0) continue;
      const lastText = lastSegmentOfKind(preservedSegments, "text");
      if (lastText && lastText.text.trim() === trimmed) continue;
      preservedSegments.push({ kind: "text", text: seg.text });
    }
  }

  const mergedMedia = mergeMediaLists(preservedMedia, finalMsg.media);
  const flatText = flatTextFromSegments(preservedSegments);
  const flatActions = flatActionsFromSegments(preservedSegments);

  const mergedFinal: MessageItem = {
    ...finalMsg,
    text: flatText || finalMsg.text,
    toolActions: flatActions.length > 0 ? flatActions : undefined,
    segments:
      preservedSegments.length > 0 ? preservedSegments : finalMsg.segments,
    ...(mergedMedia.length > 0 ? { media: mergedMedia } : {}),
    ...(finalMsg.recallDiagnostics || preservedRecall
      ? { recallDiagnostics: finalMsg.recallDiagnostics ?? preservedRecall }
      : {}),
  };

  const base = [...earlier, ...keptTrailing];
  return isParked
    ? [...base, mergedFinal].slice(-MAX_MESSAGES)
    : commitCancelledMessage(base, mergedFinal);
}

// Monotonicity guard for session history loads/reloads: prevents stale, empty,
// or shorter server snapshots from wiping an active same-session conversation.
export function reconcileLoadedMessages(
  prevList: MessageItem[],
  mapped: MessageItem[],
  options: { sameSession: boolean; isTurnPending: boolean },
): MessageItem[] {
  if (!options.sameSession) return mapped;
  if (mapped.length === 0 && prevList.length > 0) return prevList;
  if (mapped.length < prevList.length) {
    if (options.isTurnPending) return prevList;
    const prevUsers = prevList.filter((m) => m.role === "user").length;
    const mappedUsers = mapped.filter((m) => m.role === "user").length;
    if (mappedUsers < prevUsers) return prevList;
    const lastPrev = prevList[prevList.length - 1];
    const lastMapped = mapped[mapped.length - 1];
    if (
      lastPrev?.role === "assistant" &&
      !lastPrev.isError &&
      (!lastMapped || lastMapped.role !== "assistant")
    ) {
      return prevList;
    }
    if (
      lastPrev?.role === "user" &&
      (!lastMapped ||
        lastMapped.role !== "user" ||
        lastMapped.text.trim() !== lastPrev.text.trim())
    ) {
      return prevList;
    }
  }
  return mapped;
}
