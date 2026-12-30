// Rune Weaver Dashboard — Chat Space state, draft/persisted assignment, and creation helper.

import { useCallback, useEffect, useRef, useState, type MutableRefObject } from "react";
import { listSpaces, updateSessionSpace, type SpaceSummary } from "../../api";
import { normalizeSessionID } from "../../approvalsSession";
import type { ChatSpaceControl } from "./ChatSpaceChip";

interface UseChatSpaceOptions {
  initialSpaceId?: string | null;
  onClearInitialSpaceId?: () => void;
  sessionSpaceId: string | null;
  setSessionSpaceId: (spaceId: string | null) => void;
  sessionIDRef: MutableRefObject<string>;
  knownDraftIDRef: MutableRefObject<string | null>;
  sessionRefreshKey: number;
  setSessionRefreshKey: (updater: (k: number) => number) => void;
  handleNewSession: () => void;
}

export function useChatSpace({
  initialSpaceId,
  onClearInitialSpaceId,
  sessionSpaceId,
  setSessionSpaceId,
  sessionIDRef,
  knownDraftIDRef,
  sessionRefreshKey,
  setSessionRefreshKey,
  handleNewSession,
}: UseChatSpaceOptions) {
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const sessionSpaceIdRef = useRef<string | null>(sessionSpaceId);

  useEffect(() => {
    sessionSpaceIdRef.current = sessionSpaceId;
  }, [sessionSpaceId]);

  const refreshSpaces = useCallback(() => {
    listSpaces(false)
      .then((res) => setSpaces(Array.isArray(res?.spaces) ? res.spaces : []))
      .catch(() => {});
  }, []);

  useEffect(() => {
    refreshSpaces();
  }, [refreshSpaces, sessionRefreshKey]);

  const handleNewSessionInSpace = useCallback(
    (spaceId: string) => {
      handleNewSession();
      sessionSpaceIdRef.current = spaceId;
      setSessionSpaceId(spaceId);
    },
    [handleNewSession, setSessionSpaceId],
  );

  const handleNewSessionUnassigned = useCallback(() => {
    handleNewSession();
    sessionSpaceIdRef.current = null;
    setSessionSpaceId(null);
  }, [handleNewSession, setSessionSpaceId]);

  useEffect(() => {
    if (initialSpaceId && initialSpaceId.trim()) {
      const target = initialSpaceId.trim();
      onClearInitialSpaceId?.();
      handleNewSessionInSpace(target);
      refreshSpaces();
    }
  }, [initialSpaceId, onClearInitialSpaceId, handleNewSessionInSpace, refreshSpaces]);

  const handleSelectSessionSpace = useCallback(
    async (spaceId: string | null) => {
      const currentID = sessionIDRef.current;
      const isDraft =
        knownDraftIDRef.current !== null &&
        normalizeSessionID(knownDraftIDRef.current) === normalizeSessionID(currentID);
      if (!isDraft && currentID) {
        await updateSessionSpace(currentID, spaceId);
      }
      sessionSpaceIdRef.current = spaceId;
      setSessionSpaceId(spaceId);
      setSessionRefreshKey((k) => k + 1);
      refreshSpaces();
    },
    [sessionIDRef, knownDraftIDRef, setSessionRefreshKey, refreshSpaces, setSessionSpaceId],
  );

  const spaceControl: ChatSpaceControl = {
    spaces,
    activeSpaceId: sessionSpaceId,
    onSelectSpace: handleSelectSessionSpace,
    onSpaceCreated: (space: SpaceSummary) => {
      setSpaces((prev) => [space, ...prev.filter((s) => s.id !== space.id)]);
    },
    onRefreshSpaces: refreshSpaces,
  };

  return {
    setSessionSpaceId,
    sessionSpaceIdRef,
    handleNewSessionUnassigned,
    handleNewSessionInSpace,
    spaceControl,
  };
}
