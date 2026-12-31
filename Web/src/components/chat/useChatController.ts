// Rune Weaver Dashboard — Main controller hook coordinating chat session, WebSocket stream, tool actions, and metrics.

import { useCallback, useEffect, useRef, useState, type ChangeEvent, type KeyboardEvent, type TouchEvent, type WheelEvent } from "react";
import {
  isActiveRunStatus,
  parseRunTimestamp,
  personaAssistantName,
  toNonNegativeInt,
  type ToolProgress,
} from "../../api";
import { normalizeSessionID } from "../../approvalsSession";
import { useChatSettings } from "../../chatSettings";
import { useFileReviewHydration } from "../../hooks/useFileReviewHydration";
import { isMobileViewport, useIsMobile } from "../../hooks/useIsMobile";
import { useRunningRuns, type FrozenRunLogEntry } from "../../hooks/useRunningRuns";
import { useSharedWebSocket } from "../../hooks/useSharedWebSocket";
import {
  publishAgentWorking,
  usePersonaSignals,
} from "../PersonaAvatar";
import {
  collectWriteHydrationTargets,
  collectWriteReviewOwners,
} from "../writeReviewOwnership";
import {
  approvalsForSession,
  copyToClipboard,
  isParkableTurn,
  messageListHasActiveSelection,
} from "./chatHelpers";
import {
  formatSessionShort,
  loadContextTokens,
  loadInputHistory,
  loadSessionTokens,
  turnTimeoutMs,
} from "./chatHistoryRecall";
import { renderedToolActions } from "./chatTimeline";
import {
  PARKED_SETTLE_GRACE_MS,
  type ChatViewProps,
  type InFlightTurn,
  type MessageItem,
  type PendingAttachment,
} from "./chatTypes";
import { useChatActions } from "./useChatActions";
import { useChatApprovals } from "./useChatApprovals";
import { useChatHistoryLoader } from "./useChatHistoryLoader";
import { useChatSession } from "./useChatSession";
import { useChatSpace } from "./useChatSpace";
import { useChatVoice } from "./useChatVoice";
import { useChatWebSocketHandler } from "./useChatWebSocketHandler";
import { useParkedFlights } from "./useParkedFlights";

// Scroll events within this distance of the bottom re-engage stream follow mode.
const REATTACH_BOTTOM_PX = 30;

export function useChatController({
  health,
  isActive,
  initialPrompt,
  onClearInitialPrompt,
  targetSessionId,
  onClearTargetSessionId,
  initialSpaceId,
  onClearInitialSpaceId,
}: ChatViewProps) {
  const {
    settings: chatSettings,
    updateSettings: updateChatSettings,
    resetSettings: resetChatSettings,
  } = useChatSettings();
  const [chatSettingsOpen, setChatSettingsOpen] = useState(false);
  const [messages, setMessages] = useState<MessageItem[]>([]);
  const [input, setInput] = useState("");
  const [attachments, setAttachments] = useState<PendingAttachment[]>([]);
  const [attachmentError, setAttachmentError] = useState<string | null>(null);
  const [sessionSpaceId, setSessionSpaceId] = useState<string | null>(null);
  const sessionSpaceIdRef = useRef<string | null>(null);
  const [pending, setPending] = useState(false);
  const [inFlightTurn, setInFlightTurn] = useState<InFlightTurn | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [turnWarnings, setTurnWarnings] = useState<string[]>([]);
  const [copiedMessageId, setCopiedMessageId] = useState<string | null>(null);
  const copyTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const [reconnecting, setReconnecting] = useState(false);
  const [reconnectDismissed, setReconnectDismissed] = useState(false);
  const [toolProgressByCallID, setToolProgressByCallID] = useState<
    Map<string, ToolProgress>
  >(() => new Map());
  const [cancellingToolCallIDs, setCancellingToolCallIDs] = useState<Set<string>>(
    () => new Set<string>(),
  );

  // Status bar metrics
  const [lastTurnTokens, setLastTurnTokens] = useState<number | null>(null);
  const [sessionTokens, setSessionTokens] = useState<number>(0);
  const [contextTokens, setContextTokens] = useState<number>(0);
  const [activeModel, setActiveModel] = useState<string>(
    () => health?.model || "Local LLM",
  );
  const [contextLimit, setContextLimit] = useState<number>(
    () => health?.contextLength || 8192,
  );
  const [footerExpanded, setFooterExpanded] = useState(false);

  const [sidebarOpen, setSidebarOpen] = useState(() => !isMobileViewport());
  const isMobile = useIsMobile();
  const historyButtonRef = useRef<HTMLButtonElement | null>(null);

  const handleCloseSidebar = useCallback(() => {
    setSidebarOpen(false);
  }, []);

  const handleToggleSidebar = useCallback(() => {
    setSidebarOpen((previous) => !previous);
  }, []);

  const messageListRef = useRef<HTMLDivElement | null>(null);
  const lastMessageScrollTopRef = useRef(0);
  const lastMessageTouchYRef = useRef<number | null>(null);
  const userHasScrolledUpRef = useRef(false);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const inputHistoryRef = useRef<string[]>([]);
  const historyIndexRef = useRef<number>(-1);
  const draftRef = useRef<string>("");
  const isFirstMessageRef = useRef(false);
  const latestPromptRef = useRef("");
  const sessionIDRef = useRef<string>("");
  const cancelledRef = useRef(false);
  const turnSessionIDRef = useRef<string | null>(null);
  const turnTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const pendingRef = useRef(false);
  const pendingSteerRef = useRef<Array<{ id: string; text: string }>>([]);
  const lastSteerTimestampRef = useRef<number>(0);
  const pendingNormalRef = useRef<{ id: string; text: string } | null>(null);
  const inFlightTurnRef = useRef<InFlightTurn | null>(null);
  const messagesRef = useRef<MessageItem[]>(messages);
  const turnWarningsRef = useRef<string[]>([]);
  const lastTurnTokensRef = useRef<number | null>(null);
  const sessionTokensRef = useRef(sessionTokens);
  const sessionBaseRef = useRef<number>(0);
  const activeTurnStartMsRef = useRef<number | null>(null);
  const sharedRunsRef = useRef<ReadonlyArray<FrozenRunLogEntry>>([]);
  const sharedRunningIDsRef = useRef<string[]>([]);
  const contextLimitRef = useRef(contextLimit);

  useEffect(() => {
    pendingRef.current = pending;
  }, [pending]);
  useEffect(() => {
    inFlightTurnRef.current = inFlightTurn;
  }, [inFlightTurn]);
  useEffect(() => {
    messagesRef.current = messages;
  }, [messages]);
  useEffect(() => {
    turnWarningsRef.current = turnWarnings;
  }, [turnWarnings]);
  useEffect(() => {
    lastTurnTokensRef.current = lastTurnTokens;
  }, [lastTurnTokens]);
  useEffect(() => {
    sessionTokensRef.current = sessionTokens;
  }, [sessionTokens]);
  useEffect(() => {
    contextLimitRef.current = contextLimit;
  }, [contextLimit]);
  useEffect(() => {
    if (health?.model) setActiveModel(health.model);
    if (health?.contextLength) setContextLimit(health.contextLength);
  }, [health]);

  useEffect(() => {
    return () => {
      if (copyTimeoutRef.current) {
        clearTimeout(copyTimeoutRef.current);
      }
    };
  }, []);

  // Local image previews are object URLs kept in a ref so each update revokes the
  // previews that left the chip list, whichever state updater produced it.
  const attachmentsRef = useRef<PendingAttachment[]>([]);
  useEffect(() => {
    const previous = attachmentsRef.current;
    const live = new Set(
      attachments.map((entry) => entry.previewUrl).filter(Boolean),
    );
    for (const entry of previous) {
      if (entry.previewUrl && !live.has(entry.previewUrl)) {
        URL.revokeObjectURL(entry.previewUrl);
      }
    }
    attachmentsRef.current = attachments;
  }, [attachments]);
  // Drains the remaining previews when the controller unmounts so none leak.
  useEffect(() => {
    return () => {
      for (const entry of attachmentsRef.current) {
        if (entry.previewUrl) URL.revokeObjectURL(entry.previewUrl);
      }
      attachmentsRef.current = [];
    };
  }, []);

  // Pairs a chip-list change with its selection error in one composer callback.
  const handleAttachmentsChange = useCallback(
    (next: PendingAttachment[], error: string | null) => {
      setAttachments(next);
      setAttachmentError(error);
    },
    [],
  );

  const handleCopyMessage = async (id: string, text: string) => {
    const success = await copyToClipboard(text);
    if (success) {
      if (copyTimeoutRef.current) {
        clearTimeout(copyTimeoutRef.current);
      }
      setCopiedMessageId(id);
      copyTimeoutRef.current = setTimeout(() => {
        setCopiedMessageId(null);
        copyTimeoutRef.current = null;
      }, 2000);
    }
  };

  const {
    parkedFlightsRef,
    backgroundRunningIDs,
    backgroundRunningRef,
    trimmedLiveFlights,
    setTrimmedLiveFlights,
    markBackgroundRunning,
    reapExpiredFlightsAndSurface,
    parkFlight,
    updateParkedFlightFromFrame,
  } = useParkedFlights();

  const { persona } = usePersonaSignals();
  const personaDisplayName = personaAssistantName(persona);
  const agentWorking = pending || backgroundRunningIDs.length > 0;
  useEffect(() => {
    publishAgentWorking(agentWorking);
  }, [agentWorking]);

  const clearTurnTimeout = useCallback(() => {
    if (turnTimeoutRef.current != null) {
      clearTimeout(turnTimeoutRef.current);
      turnTimeoutRef.current = null;
    }
  }, []);

  const armTurnTimeout = useCallback(() => {
    if (turnTimeoutRef.current != null) {
      clearTimeout(turnTimeoutRef.current);
    }
    const schedule = () => {
      const budgetMs = turnTimeoutMs(contextLimitRef.current);
      turnTimeoutRef.current = setTimeout(() => {
        turnTimeoutRef.current = null;
        const budgetMinutes = Math.max(1, Math.round(budgetMs / 60000));
        setError(
          `Still working. No progress for ${budgetMinutes} minutes but the turn is still running. Cancel remains available if you want to stop it.`,
        );
        schedule();
      }, budgetMs);
    };
    schedule();
  }, []);

  const forgetToolCall = useCallback((callID: string) => {
    setToolProgressByCallID((previous) => {
      if (!previous.has(callID)) return previous;
      const next = new Map(previous);
      next.delete(callID);
      return next;
    });
    setCancellingToolCallIDs((previous) => {
      if (!previous.has(callID)) return previous;
      const next = new Set(previous);
      next.delete(callID);
      return next;
    });
  }, []);

  const forgetToolCancelMark = useCallback((callID: string) => {
    setCancellingToolCallIDs((previous) => {
      if (!previous.has(callID)) return previous;
      const next = new Set(previous);
      next.delete(callID);
      return next;
    });
  }, []);

  const clearAllToolProgress = useCallback(() => {
    setToolProgressByCallID((previous) =>
      previous.size === 0 ? previous : new Map<string, ToolProgress>(),
    );
    setCancellingToolCallIDs((previous) =>
      previous.size === 0 ? previous : new Set<string>(),
    );
  }, []);

  const { runs: sharedRuns, runningIDs: sharedRunningIDs } = useRunningRuns();

  const handleParkActiveFlight = useCallback(() => {
    const outgoingID = sessionIDRef.current;
    const normalizedOutgoing = normalizeSessionID(outgoingID);
    // Park only a live turn bound to the outgoing session; idle switches keep
    // a pending parked flight's badge and prune expired shells first.
    const isLiveTurn = isParkableTurn(
      pendingRef.current,
      turnSessionIDRef.current,
      outgoingID,
    );
    if (isLiveTurn) {
      parkFlight(
        outgoingID,
        inFlightTurnRef.current,
        messagesRef.current,
        turnWarningsRef.current,
        lastTurnTokensRef.current,
        sessionBaseRef.current,
        cancelledRef.current,
      );
    } else if (normalizedOutgoing) {
      reapExpiredFlightsAndSurface();
      if (!parkedFlightsRef.current.get(normalizedOutgoing)?.pending) {
        markBackgroundRunning(normalizedOutgoing, false);
      }
    }
    clearTurnTimeout();
  }, [parkFlight, markBackgroundRunning, clearTurnTimeout, reapExpiredFlightsAndSurface, parkedFlightsRef]);

  const handleRestoreParkedFlight = useCallback(
    (id: string) => {
      const key = normalizeSessionID(id);
      if (!key) return;
      reapExpiredFlightsAndSurface();
      const parked = parkedFlightsRef.current.get(key);
      if (!parked) {
        markBackgroundRunning(key, false);
        return;
      }
      if (!parked.pending) {
        if (parked.warnings.length > 0) {
          setTurnWarnings([...parked.warnings]);
        }
        if (parked.turnTokens != null) {
          setLastTurnTokens(parked.turnTokens);
        }
        if (parked.completedMessage) {
          const restoredMessages = [
            ...(parked.messages ?? []),
            parked.completedMessage,
          ];
          setMessages(restoredMessages);
          messagesRef.current = restoredMessages;
        }
        parkedFlightsRef.current.delete(key);
        markBackgroundRunning(key, false);
        return;
      }
      parkedFlightsRef.current.delete(key);
      markBackgroundRunning(key, false);
      cancelledRef.current = parked.cancelled;
      sessionBaseRef.current = parked.base;
      if (parked.turnTokens != null) {
        setLastTurnTokens(parked.turnTokens);
        lastTurnTokensRef.current = parked.turnTokens;
        setSessionTokens(parked.base + parked.turnTokens);
      }
      if (parked.warnings.length > 0) {
        setTurnWarnings([...parked.warnings]);
      }
      if (parked.messages) {
        setMessages(parked.messages);
        messagesRef.current = parked.messages;
      }
      if (parked.turn) {
        setInFlightTurn(parked.turn);
        inFlightTurnRef.current = parked.turn;
      }
      setPending(true);
      pendingRef.current = true;
      turnSessionIDRef.current = id;
      activeTurnStartMsRef.current = Date.now();
      armTurnTimeout();
    },
    [reapExpiredFlightsAndSurface, parkedFlightsRef, markBackgroundRunning, armTurnTimeout],
  );

  const handleResetSessionTurnState = useCallback((nextID: string) => {
    userHasScrolledUpRef.current = false;
    setMessages([]);
    setInFlightTurn(null);
    inFlightTurnRef.current = null;
    setPending(false);
    pendingRef.current = false;
    turnSessionIDRef.current = null;
    activeTurnStartMsRef.current = null;
    cancelledRef.current = false;
    clearAllToolProgress();
    setError(null);
    setTurnWarnings([]);
    turnWarningsRef.current = [];
    setLastTurnTokens(null);
    lastTurnTokensRef.current = null;
    const fresh = loadSessionTokens(nextID);
    setSessionTokens(fresh);
    sessionTokensRef.current = fresh;
    sessionBaseRef.current = fresh;
    const freshContext = loadContextTokens(nextID);
    setContextTokens(freshContext);
    inputHistoryRef.current = loadInputHistory(nextID);
    historyIndexRef.current = -1;
    draftRef.current = "";
  }, [clearAllToolProgress]);

  const {
    sessionID,
    setSessionID,
    sessionRefreshKey,
    setSessionRefreshKey,
    setSessionGoalId,
    sessionGoal,
    setSessionGoal,
    sessionGoalIdRef,
    goalDrawerOpen,
    setGoalDrawerOpen,
    goalChipRef,
    didRecoverSessionRef,
    knownDraftIDRef,
    handleNewSession,
    handleSelectSession,
  } = useChatSession({
    initialPrompt,
    onClearInitialPrompt,
    targetSessionId,
    onClearTargetSessionId,
    onParkActiveFlight: handleParkActiveFlight,
    onRestoreParkedFlight: handleRestoreParkedFlight,
    onResetSessionTurnState: handleResetSessionTurnState,
    onSendPrompt: (promptText, sid) => {
      void send(promptText, sid, chatSettings.autoSpeakReplies ? { speakResponse: true } : undefined);
    },
    sessionIDRef,
  });

  const {
    pendingApprovals,
    setPendingApprovals,
    decidingApprovalIDs,
    refreshApprovals,
    handleDecideApproval,
    handleRespondQuestion,
  } = useChatApprovals({ sessionID, onError: setError });

  const { reloadActiveHistory, tryAdoptReloadedTurn } = useChatHistoryLoader({
    sessionID,
    sessionIDRef,
    knownDraftIDRef,
    didRecoverSessionRef,
    turnSessionIDRef,
    pendingRef,
    cancelledRef,
    activeTurnStartMsRef,
    messagesRef,
    sharedRunsRef,
    sharedRunningIDsRef,
    parkedFlightsRef,
    backgroundRunningRef,
    inputHistoryRef,
    historyIndexRef,
    draftRef,
    sessionBaseRef,
    inFlightTurnRef,
    lastTurnTokensRef,
    setSessionID,
    setMessages,
    setInFlightTurn,
    setPending,
    setSessionTokens,
    setContextTokens,
    setLastTurnTokens,
    setSessionGoalId,
    setSessionSpaceId,
    armTurnTimeout,
    clearTurnTimeout,
    markBackgroundRunning,
    reapExpiredFlightsAndSurface,
    refreshApprovals,
    reconcileReconnecting: () => {
      if (reconnecting && isOpen()) setReconnecting(false);
    },
    isOpen: () => isOpen(),
    sharedRuns,
    sharedRunningIDs,
  });

  const {
    preNameSessionIfFirst,
    handleCancelTool,
    handleSteer,
    handleCancel,
    send,
  } = useChatActions({
    input,
    setInput,
    attachments,
    setAttachments,
    pending,
    setPending,
    sessionID,
    setSessionID,
    messages,
    setMessages,
    inFlightTurnRef,
    setInFlightTurn,
    setError,
    setTurnWarnings,
    setActiveModel,
    setContextLimit,
    setLastTurnTokens,
    setSessionTokens,
    setContextTokens,
    setCancellingToolCallIDs,
    clearAllToolProgress,
    forgetToolCall,
    armTurnTimeout,
    clearTurnTimeout,
    refreshApprovals,
    reconcileReconnecting: () => {
      if (reconnecting && isOpen()) setReconnecting(false);
    },
    setSessionRefreshKey,
    isOpen: () => isOpen(),
    sendMessage: (msg) => sendMessage(msg as Parameters<typeof sendMessage>[0]),
    health,
    markBackgroundRunning,
    onUnlockVoice: () => unlockVoiceRef.current?.(),

    sessionIDRef,
    turnSessionIDRef,
    cancelledRef,
    knownDraftIDRef,
    pendingRef,
    isFirstMessageRef,
    latestPromptRef,
    pendingSteerRef,
    pendingNormalRef,
    lastSteerTimestampRef,
    sessionTokensRef,
    sessionBaseRef,
    sessionSpaceIdRef,
    activeTurnStartMsRef,
    inputHistoryRef,
    historyIndexRef,
    draftRef,
    textareaRef,
    userHasScrolledUpRef,
    parkedFlightsRef,
  });

  const { handleWSMessage } = useChatWebSocketHandler({
    sessionIDRef,
    turnSessionIDRef,
    pendingRef,
    cancelledRef,
    activeTurnStartMsRef,
    inFlightTurnRef,
    sessionGoalIdRef,
    sessionTokensRef,
    sessionBaseRef,
    pendingSteerRef,
    pendingNormalRef,
    inputHistoryRef,
    latestPromptRef,
    parkedFlightsRef,

    setSessionID,
    setInFlightTurn,
    setPending,
    setMessages,
    setInput,
    setError,
    setTurnWarnings,
    setPendingApprovals,
    setToolProgressByCallID,
    setSessionGoal,
    setActiveModel,
    setContextLimit,
    setLastTurnTokens,
    setSessionTokens,
    setContextTokens,

    armTurnTimeout,
    clearTurnTimeout,
    clearAllToolProgress,
    forgetToolCall,
    forgetToolCancelMark,
    refreshApprovals,
    updateParkedFlightFromFrame,
    markBackgroundRunning,
    preNameSessionIfFirst,
  });

  const handleWSClose = useCallback(() => {
    setReconnecting(true);
    setReconnectDismissed(false);
    if (turnTimeoutRef.current != null) {
      clearTimeout(turnTimeoutRef.current);
      turnTimeoutRef.current = null;
    }
  }, []);

  const handleWSOpen = useCallback(() => {
    setReconnecting(false);
    reapExpiredFlightsAndSurface();
    if (!pendingRef.current || cancelledRef.current) {
      void tryAdoptReloadedTurn();
      return;
    }
    const activeNorm = normalizeSessionID(sessionIDRef.current);
    if (!activeNorm) {
      armTurnTimeout();
      return;
    }
    const turnSID = turnSessionIDRef.current;
    if (turnSID != null && normalizeSessionID(turnSID) !== activeNorm) {
      return;
    }
    if (sharedRunningIDsRef.current.includes(activeNorm)) {
      armTurnTimeout();
      return;
    }
    const startedAt = activeTurnStartMsRef.current;
    if (startedAt == null || Date.now() - startedAt < PARKED_SETTLE_GRACE_MS) {
      armTurnTimeout();
      return;
    }
    let hasSettledEvidence = false;
    let stillRunning = false;
    for (const run of sharedRunsRef.current) {
      const raw = (run as { sessionID?: unknown }).sessionID;
      const norm = normalizeSessionID(typeof raw === "string" ? raw : null);
      if (norm !== activeNorm) continue;
      const status = (run as { status?: unknown }).status;
      if (isActiveRunStatus(typeof status === "string" ? status : undefined)) {
        stillRunning = true;
        break;
      }
      const ts = parseRunTimestamp(
        (run as { timestamp?: unknown }).timestamp as string | number,
      ).getTime();
      if (!Number.isFinite(ts) || ts <= 0) continue;
      if (ts >= startedAt - 5000) {
        hasSettledEvidence = true;
        break;
      }
    }
    if (stillRunning || !hasSettledEvidence) {
      armTurnTimeout();
      return;
    }
    clearTurnTimeout();
    turnSessionIDRef.current = null;
    activeTurnStartMsRef.current = null;
    pendingRef.current = false;
    setInFlightTurn(null);
    inFlightTurnRef.current = null;
    setPending(false);
    markBackgroundRunning(activeNorm, false);
    reloadActiveHistory(sessionIDRef.current);
  }, [armTurnTimeout, clearTurnTimeout, markBackgroundRunning, reloadActiveHistory, reapExpiredFlightsAndSurface, tryAdoptReloadedTurn, sessionIDRef]);

  const voiceFrameHandlerRef = useRef<((data: Parameters<typeof handleWSMessage>[0]) => boolean) | null>(null);
  const unlockVoiceRef = useRef<(() => void) | null>(null);
  const handleWSWithVoice = useCallback(
    (data: Parameters<typeof handleWSMessage>[0]) => {
      if (voiceFrameHandlerRef.current?.(data)) return;
      handleWSMessage(data);
    },
    [handleWSMessage],
  );

  const { sendMessage, isOpen, retryConnection } = useSharedWebSocket(
    handleWSWithVoice,
    handleWSClose,
    handleWSOpen,
  );

  const handleRetryConnection = useCallback(() => {
    retryConnection();
    if (isOpen()) setReconnecting(false);
  }, [retryConnection, isOpen]);

  useEffect(() => {
    return () => {
      if (turnTimeoutRef.current != null) {
        clearTimeout(turnTimeoutRef.current);
        turnTimeoutRef.current = null;
      }
    };
  }, []);

  useEffect(() => {
    if (!chatSettings.autoScrollOnStream) return;
    if (userHasScrolledUpRef.current) return;
    const el = messageListRef.current;
    if (el && messageListHasActiveSelection(el) === false) {
      el.scrollTop = el.scrollHeight;
    }
  }, [messages, pending, inFlightTurn, chatSettings.autoScrollOnStream]);

  const handleMessageListScroll = useCallback(() => {
    const el = messageListRef.current;
    if (!el) return;
    const distanceFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
    // Re-attach first: a content shrink clamps scrollTop to the new bottom,
    // which must read as "back at bottom", not as an upward scroll.
    if (distanceFromBottom <= REATTACH_BOTTOM_PX) {
      userHasScrolledUpRef.current = false;
    } else if (el.scrollTop < lastMessageScrollTopRef.current) {
      userHasScrolledUpRef.current = true;
    }
    lastMessageScrollTopRef.current = el.scrollTop;
  }, []);

  const handleMessageListWheel = useCallback(
    (event: WheelEvent<HTMLElement>) => {
      if (event.deltaY < 0) {
        userHasScrolledUpRef.current = true;
      }
    },
    [],
  );

  const handleMessageListTouchStart = useCallback(
    (event: TouchEvent<HTMLElement>) => {
      const touch = event.touches[0];
      lastMessageTouchYRef.current = touch ? touch.clientY : null;
    },
    [],
  );

  const handleMessageListTouchMove = useCallback(
    (event: TouchEvent<HTMLElement>) => {
      const touch = event.touches[0];
      if (!touch) return;
      if (
        lastMessageTouchYRef.current != null &&
        touch.clientY > lastMessageTouchYRef.current
      ) {
        userHasScrolledUpRef.current = true;
      }
      lastMessageTouchYRef.current = touch.clientY;
    },
    [],
  );

  const handleInputChange = (event: ChangeEvent<HTMLTextAreaElement>) => {
    const next = event.target.value;
    if (historyIndexRef.current !== -1) {
      historyIndexRef.current = -1;
      draftRef.current = next;
    }
    setInput(next);
    const target = event.target;
    target.style.height = "auto";
    const maxHeight = 240;
    target.style.height = `${Math.min(target.scrollHeight, maxHeight)}px`;
  };

  const applyHistoryRecall = (value: string, target: HTMLTextAreaElement) => {
    setInput(value);
    const settle = () => {
      const el = textareaRef.current ?? target;
      el.style.height = "auto";
      el.style.height = `${Math.min(el.scrollHeight, 240)}px`;
      const end = el.value.length;
      el.selectionStart = end;
      el.selectionEnd = end;
    };
    if (typeof requestAnimationFrame === "function") {
      requestAnimationFrame(settle);
    } else {
      setTimeout(settle, 0);
    }
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.nativeEvent?.isComposing || (event as unknown as { isComposing?: boolean }).isComposing) return;
    if (
      event.key === "ArrowUp" &&
      !event.shiftKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !event.altKey
    ) {
      const target = event.currentTarget;
      const caret = target.selectionStart ?? 0;
      const end = target.selectionEnd ?? 0;
      if (caret === end && !target.value.slice(0, caret).includes("\n")) {
        event.preventDefault();
        const history = inputHistoryRef.current;
        if (history.length === 0) return;
        if (historyIndexRef.current === -1) {
          draftRef.current = target.value;
          historyIndexRef.current = history.length - 1;
        } else if (historyIndexRef.current > 0) {
          historyIndexRef.current -= 1;
        }
        applyHistoryRecall(history[historyIndexRef.current], target);
        return;
      }
    }
    if (
      event.key === "ArrowDown" &&
      !event.shiftKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !event.altKey
    ) {
      const target = event.currentTarget;
      const caret = target.selectionStart ?? 0;
      const end = target.selectionEnd ?? 0;
      if (caret === end && !target.value.slice(caret).includes("\n")) {
        event.preventDefault();
        const history = inputHistoryRef.current;
        if (historyIndexRef.current === -1) return;
        if (historyIndexRef.current < history.length - 1) {
          historyIndexRef.current += 1;
          applyHistoryRecall(history[historyIndexRef.current], target);
        } else {
          historyIndexRef.current = -1;
          applyHistoryRecall(draftRef.current, target);
        }
        return;
      }
    }
    const isSubmit = chatSettings.sendOnEnter
      ? event.key === "Enter" && !event.shiftKey
      : event.key === "Enter" && (event.metaKey || event.ctrlKey);

    if (isSubmit) {
      event.preventDefault();
      if (pending) {
        handleSteer();
      } else {
        void send(undefined, undefined, chatSettings.autoSpeakReplies ? { speakResponse: true } : undefined);
      }
    }
  };

  const safeContextTokens = toNonNegativeInt(contextTokens) ?? 0;
  const safeSessionTokens = toNonNegativeInt(sessionTokens) ?? 0;
  const safeContextLimit = toNonNegativeInt(contextLimit) ?? 0;
  const safeTurnTokens =
    lastTurnTokens == null ? null : (toNonNegativeInt(lastTurnTokens) ?? 0);
  const pct =
    safeContextLimit > 0
      ? Math.min(
          100,
          Math.max(0, Math.round((safeContextTokens / safeContextLimit) * 100)),
        )
      : 0;
  const sessionShort = formatSessionShort(safeSessionTokens);
  const sessionApprovals = approvalsForSession(pendingApprovals, sessionID);
  const sessionPendingCount = sessionApprovals.length;

  const voice = useChatVoice({
    sessionIDRef,
    pending,
    inFlightText: inFlightTurn?.text ?? "",
    sessionApprovals,
    chatSettings,
    updateChatSettings,
    setInput,
    sendPrompt: (overrideText, overrideSessionID, options) =>
      send(overrideText, overrideSessionID, options),
    cancelTurn: handleCancel,
    sendWSMessage: (msg) => sendMessage(msg as Parameters<typeof sendMessage>[0]),
  });
  voiceFrameHandlerRef.current = voice.handleVoiceWSFrame;
  unlockVoiceRef.current = voice.unlockPlayback;
  const { unlockPlayback: unlockVoicePlayback, stopPlayback: stopVoicePlayback } = voice;
  const handleUpdateChatSettings = useCallback((patch: Partial<typeof chatSettings>) => {
    if (patch.autoSpeakReplies === true) unlockVoicePlayback();
    else if (patch.autoSpeakReplies === false) stopVoicePlayback();
    updateChatSettings(patch);
  }, [updateChatSettings, unlockVoicePlayback, stopVoicePlayback]);

  const renderedActions = renderedToolActions(
    messages,
    pending ? inFlightTurn : null,
  );
  const writeReviewOwners = collectWriteReviewOwners(renderedActions);
  const writeHydrationTargets = collectWriteHydrationTargets(renderedActions);
  const writeReviewStates = useFileReviewHydration(writeHydrationTargets);

  const {
    sessionSpaceIdRef: spaceRef,
    handleNewSessionUnassigned,
    handleNewSessionInSpace,
    spaceControl,
  } = useChatSpace({
    initialSpaceId, onClearInitialSpaceId, sessionSpaceId, setSessionSpaceId,
    sessionIDRef, knownDraftIDRef, sessionRefreshKey, setSessionRefreshKey, handleNewSession,
  });
  sessionSpaceIdRef.current = spaceRef.current;

  return {
    sessionID,
    sessionRefreshKey,
    sessionGoal,
    sessionPendingCount,
    sessionApprovals,
    sidebarOpen,
    setSidebarOpen,
    isMobile,
    historyButtonRef,
    goalChipRef,
    goalDrawerOpen,
    setGoalDrawerOpen,
    handleCloseSidebar,
    handleToggleSidebar,
    handleSelectSession,
    handleNewSession: handleNewSessionUnassigned,
    handleNewSessionInSpace,
    spaceControl,
    personaDisplayName,
    chatSettings,
    chatSettingsOpen,
    setChatSettingsOpen,
    updateChatSettings: handleUpdateChatSettings,
    resetChatSettings,
    reconnecting,
    reconnectDismissed,
    setReconnectDismissed,
    handleRetryConnection,
    messages,
    pending,
    inFlightTurn,
    messageListRef,
    handleMessageListScroll,
    handleMessageListWheel,
    handleMessageListTouchStart,
    handleMessageListTouchMove,
    error,
    trimmedLiveFlights,
    setTrimmedLiveFlights,
    turnWarnings,
    setTurnWarnings,
    toolProgressByCallID,
    cancellingToolCallIDs,
    copiedMessageId,
    handleCopyMessage,
    handleCancelTool,
    writeReviewOwners,
    writeReviewStates,
    decidingApprovalIDs,
    handleDecideApproval,
    handleRespondQuestion,
    textareaRef,
    input,
    handleInputChange,
    handleKeyDown,
    handleCancel,
    handleSteer,
    send,
    attachments,
    attachmentError,
    handleAttachmentsChange,
    footerExpanded,
    setFooterExpanded,
    pct,
    sessionShort,
    safeTurnTokens,
    safeContextTokens,
    safeContextLimit,
    safeSessionTokens,
    activeModel,
    pendingApprovals,
    backgroundRunningIDs,
    isActive,
    voice,
  };
}
